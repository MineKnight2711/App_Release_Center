import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_management_center/app/controllers/app_shell_controller.dart';
import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/modules/analytics/analytics_view.dart';
import 'package:app_management_center/app/modules/analytics/feature_analytics_service.dart';
import 'package:app_management_center/app/models/pro_entitlement.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/app_lock_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/auth_service.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/viet_qr_builder.dart';
import 'package:app_management_center/app/services/windows_auto_start_service.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/battery_progress_painter.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:app_management_center/app/theme/workspace_wallpaper.dart';
import 'package:app_management_center/app/views/account_deletion_dialog.dart';
import 'package:app_management_center/app/views/battery_progress_track.dart';
import 'package:app_management_center/app/views/privacy_policy_link.dart';
import 'package:app_management_center/app/views/pro_badge.dart';
import 'package:app_management_center/app/views/pro_paywall_dialog.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

part 'app_settings_battery.dart';

/// Lightweight metadata describing one pin-able module for the Settings
/// "Thanh bên & Không gian" section without coupling Settings to HomeView parts.
class SettingsPinnedToolOption {
  const SettingsPinnedToolOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
}

/// Full-frame 2-column Master–Detail Settings page embedded directly inside the
/// Desktop Workspace Host (no popup dialog covering the Activity Rail).
class AppSettingsView extends StatelessWidget {
  const AppSettingsView({
    super.key,
    required this.onClose,
    this.availableTools = const [],
  });

  final VoidCallback onClose;
  final List<SettingsPinnedToolOption> availableTools;

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final palette = AppCyberTheme.palette;

    final frameRadius = (palette.isClay || palette.isGlass)
        ? palette.panelRadius
        : (palette.isProBasic ? 0.0 : 12.0);

    return Container(
      key: const Key('app-settings-view'),
      padding: palette.isProBasic ? EdgeInsets.zero : const EdgeInsets.all(14),
      child: Container(
        decoration: palette.isProBasic
            ? BoxDecoration(color: palette.base)
            : (palette.isClay
                ? AppCyberTheme.panelDecoration()
                : (palette.isGlass
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(frameRadius),
                        boxShadow: buildGlassBoxShadows(palette),
                      )
                    : BoxDecoration(
                        color: AppCyberTheme.panelBackground.withValues(
                          alpha: 0.94,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: palette.cardBorder),
                      ))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(frameRadius),
          child: Stack(
            children: [
              if (palette.isGlass)
                Positioned.fill(
                  child: Obx(() {
                    final settings = Get.find<AppSettingsService>();
                    settings.glassTransparency.value;
                    settings.glassGloss.value;
                    settings.glassBlur.value;
                    final blur = AppCyberTheme.effectiveGlassBlurSigma;
                    final fillBox = DecoratedBox(
                      decoration: AppCyberTheme.panelDecoration(),
                    );
                    return RepaintBoundary(
                      child: blur > 0.1
                          ? BackdropFilter(
                              filter: ui.ImageFilter.blur(
                                sigmaX: blur,
                                sigmaY: blur,
                              ),
                              child: fillBox,
                            )
                          : fillBox,
                    );
                  }),
                ),
              if (palette.isGlass)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Obx(() {
                      final settings = Get.find<AppSettingsService>();
                      settings.glassGloss.value;
                      return CustomPaint(
                        painter: GlassEdgePainter(
                          radius: frameRadius,
                          rimTop: palette.glassRimTop,
                          rimBottom: palette.glassRimBottom,
                          sheenColor: palette.glassSheen,
                          accentTint: palette.accent,
                          includeSheen: true,
                          gloss: AppCyberTheme.glassGloss,
                        ),
                      );
                    }),
                  ),
                ),
              Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Page header
            Padding(
              padding: palette.isProBasic
                  ? const EdgeInsets.fromLTRB(20, 10, 12, 10)
                  : const EdgeInsets.fromLTRB(18, 12, 12, 12),
              child: Row(
                children: [
                  if (!palette.isProBasic) ...[
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: palette.accent.withValues(alpha: 0.42),
                        ),
                      ),
                      child: Icon(
                        Icons.settings_outlined,
                        size: 18,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Obx(() {
                      AppLocaleService.currentLanguage;
                      final active = shell.settingsSection.value;
                      if (palette.isProBasic) {
                        return Text(
                          tr('settings.title'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('settings.title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            active.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppCyberTheme.uiTextStyle(
                              size: 11.8,
                              color: AppCyberTheme.textMuted,
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                  IconButton(
                    key: const Key('close-app-settings'),
                    tooltip: tr('common.close'),
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.line),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 640;
                  return Obx(() {
                    AppLocaleService.currentLanguage;
                    final section = shell.settingsSection.value;
                    if (!wide) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _SettingsCompactTabs(
                            selected: section,
                            onSelect: (next) =>
                                shell.settingsSection.value = next,
                          ),
                          Divider(height: 1, color: palette.line),
                          Expanded(
                            child: _SettingsDetailPane(
                              section: section,
                              availableTools: availableTools,
                            ),
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SettingsMasterRail(
                          selected: section,
                          onSelect: (next) =>
                              shell.settingsSection.value = next,
                        ),
                        VerticalDivider(width: 1, color: palette.line),
                        Expanded(
                          child: _SettingsDetailPane(
                            section: section,
                            availableTools: availableTools,
                          ),
                        ),
                      ],
                    );
                  });
                },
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

extension _ShellSettingsSectionMeta on ShellSettingsSection {
  IconData get icon {
    return switch (this) {
      ShellSettingsSection.appearance => Icons.palette_outlined,
      ShellSettingsSection.billing => Icons.workspace_premium_outlined,
      ShellSettingsSection.workspace => Icons.view_sidebar_outlined,
      ShellSettingsSection.security => Icons.shield_outlined,
      ShellSettingsSection.analytics => Icons.insights_outlined,
    };
  }

  String get subtitle {
    return switch (this) {
      ShellSettingsSection.appearance => tr('settings.section_appearance_sub'),
      ShellSettingsSection.billing => tr('settings.section_billing_sub'),
      ShellSettingsSection.workspace => tr('settings.section_workspace_sub'),
      ShellSettingsSection.security => tr('settings.section_security_sub'),
      ShellSettingsSection.analytics => tr('settings.section_analytics_sub'),
    };
  }
}

class _SettingsMasterRail extends StatelessWidget {
  const _SettingsMasterRail({required this.selected, required this.onSelect});

  final ShellSettingsSection selected;
  final ValueChanged<ShellSettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      width: palette.isProBasic ? 188 : 236,
      padding: EdgeInsets.all(palette.isProBasic ? 10 : 12),
      color: palette.isGlass
          ? Colors.transparent
          : (palette.isProBasic
                ? palette.panel
                : AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.45)),
      child: ListView(
        children: [
          for (final section in ShellSettingsSection.available) ...[
            _SettingsSectionTile(
              section: section,
              selected: selected == section,
              palette: palette,
              onTap: () => onSelect(section),
            ),
            SizedBox(height: palette.isProBasic ? 2 : 6),
          ],
        ],
      ),
    );
  }
}

class _SettingsSectionTile extends StatelessWidget {
  const _SettingsSectionTile({
    required this.section,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final ShellSettingsSection section;
  final bool selected;
  final AppPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (palette.isProBasic) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('settings-section-${section.name}'),
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? palette.surfaceHighest : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Icon(
                  section.icon,
                  size: 16,
                  color: selected ? palette.textPrimary : palette.textMuted,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    section.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 12.4,
                      weight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? palette.textPrimary : palette.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('settings-section-${section.name}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? palette.accent.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                section.icon,
                size: 18,
                color: selected ? palette.accent : AppCyberTheme.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            section.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppCyberTheme.uiTextStyle(
                              size: 12.4,
                              weight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: selected
                                  ? AppCyberTheme.textPrimary
                                  : AppCyberTheme.textMuted,
                            ),
                          ),
                        ),
                        if (section == ShellSettingsSection.billing) ...[
                          const SizedBox(width: 6),
                          ProBadge(
                            compact: true,
                            locked: !isCurrentUserPro(),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      section.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 10.6,
                        color: AppCyberTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsCompactTabs extends StatelessWidget {
  const _SettingsCompactTabs({required this.selected, required this.onSelect});

  final ShellSettingsSection selected;
  final ValueChanged<ShellSettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          for (final section in ShellSettingsSection.available) ...[
            ChoiceChip(
              key: Key('settings-section-${section.name}'),
              avatar: Icon(section.icon, size: 16),
              label: Text(section.label),
              selected: selected == section,
              onSelected: (_) => onSelect(section),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _SettingsDetailPane extends StatelessWidget {
  const _SettingsDetailPane({
    required this.section,
    required this.availableTools,
  });

  final ShellSettingsSection section;
  final List<SettingsPinnedToolOption> availableTools;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: switch (section) {
            ShellSettingsSection.appearance => const _AppearanceSettingsSection(),
            ShellSettingsSection.billing => const _BillingSettingsSection(),
            ShellSettingsSection.workspace => _WorkspaceSettingsSection(
              availableTools: availableTools,
            ),
            ShellSettingsSection.security => const _SecuritySettingsSection(),
            ShellSettingsSection.analytics => const _AnalyticsSettingsSection(),
          },
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({
    required this.title,
    this.hintTooltip,
    required this.child,
  });

  final String title;
  final String? hintTooltip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;

    if (palette.isProBasic) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            child,
            const SizedBox(height: 20),
            Divider(height: 1, color: palette.line),
          ],
        ),
      );
    }

    Widget buildCard() {
      return Container(
        width: double.infinity,
        decoration: AppCyberTheme.gridShellDecoration(),
        child: CustomPaint(
          foregroundPainter: palette.isClay
              ? ClayInnerRimPainter(
                  radius: palette.cardRadius,
                  highlightColor: palette.clayInnerHighlight,
                  shadowColor: palette.clayInnerShadow,
                  depth: 0.85,
                )
              : (palette.isGlass
                  ? GlassEdgePainter(
                      radius: palette.cardRadius,
                      rimTop: palette.glassRimTop,
                      rimBottom: palette.glassRimBottom,
                      sheenColor: palette.glassSheen,
                      includeSheen: AppCyberTheme.glassGloss > 0.25,
                      strokeWidth: 1.0,
                      gloss: AppCyberTheme.glassGloss * 0.85,
                    )
                  : null),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (hintTooltip != null) ...[
                        const SizedBox(width: 6),
                        Tooltip(
                          message: hintTooltip!,
                          child: Icon(
                            Icons.info_outline_rounded,
                            size: 15,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  child,
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (palette.isGlass && Get.isRegistered<AppSettingsService>()) {
      final settings = Get.find<AppSettingsService>();
      return Obx(() {
        settings.glassTransparency.value;
        settings.glassGloss.value;
        return buildCard();
      });
    }
    return buildCard();
  }
}

class _AppearanceSettingsSection extends StatelessWidget {
  const _AppearanceSettingsSection();

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    final theme = Get.find<ThemeService>();
    final isProBasic = AppCyberTheme.isProBasic;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _LanguageSettingsCard(),
        if (!isProBasic) const SizedBox(height: 16),
        _SettingsCard(
          title: tr('settings.theme_card_title'),
          hintTooltip: tr('settings.theme_card_hint'),
          child: Obx(() {
            AppLocaleService.currentLanguage;
            final pro = Get.isRegistered<ProSubscriptionService>()
                ? Get.find<ProSubscriptionService>()
                : null;
            pro?.entitlement.value;
            pro?.previewTheme.value;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final choice in AppThemeChoice.available)
                  _ThemePreviewCard(
                    choice: choice,
                    selected: theme.choice.value == choice,
                    locked: !isThemeUnlockedForCurrentUser(choice),
                    onTap: () {
                      if (!isThemeUnlockedForCurrentUser(choice)) {
                        unawaited(
                          showProPaywallDialog(context, requestedTheme: choice),
                        );
                        return;
                      }
                      unawaited(theme.setChoice(choice));
                    },
                  ),
              ],
            );
          }),
        ),
        if (!isMacStoreBuild) ...[
          const SizedBox(height: 16),
          const _BatteryProgressSettingsCard(),
        ],
        if (!isMacStoreBuild && !isProBasic) ...[
          const SizedBox(height: 16),
          const _GlassEffectsSettingsCard(),
          const SizedBox(height: 16),
          const _WorkspaceWallpaperSettingsCard(),
        ],
        const SizedBox(height: 16),
        _SettingsCard(
          title: tr('settings.scale_title'),
          hintTooltip: tr('settings.scale_hint'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Obx(
                () => _SettingsScaleControl(
                  id: 'font',
                  title: tr('settings.font_scale'),
                  description: isProBasic
                      ? ''
                      : trBi(
                          'Điều chỉnh chữ trong toàn bộ ứng dụng.',
                          'Adjusts text size across the entire app.',
                        ),
                  value: settings.fontScale.value,
                  min: AppSettingsService.minFontScale,
                  max: AppSettingsService.maxFontScale,
                  onChanged: settings.setFontScale,
                ),
              ),
              const SizedBox(height: 8),
              Obx(
                () => _SettingsScaleControl(
                  id: 'interface',
                  title: tr('settings.interface_scale'),
                  description: isProBasic
                      ? ''
                      : trBi(
                          'Phóng to hoặc thu nhỏ nút, biểu tượng, khoảng cách và chữ.',
                          'Scales buttons, icons, spacing and text together.',
                        ),
                  value: settings.interfaceScale.value,
                  min: AppSettingsService.minInterfaceScale,
                  max: AppSettingsService.maxInterfaceScale,
                  onChanged: settings.setInterfaceScale,
                ),
              ),
              const SizedBox(height: 10),
              if (isProBasic)
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const Key('reset-display-settings'),
                    onPressed: () => unawaited(settings.resetDisplay()),
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: Text(tr('settings.reset_scale')),
                  ),
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppCyberTheme.panelBackgroundStrong.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppCyberTheme.palette.line),
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Text(
                        'App Management Center',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () {},
                            icon: const Icon(
                              Icons.rocket_launch_outlined,
                              size: 16,
                            ),
                            label: Text(tr('settings.sample_release')),
                          ),
                          OutlinedButton.icon(
                            key: const Key('reset-display-settings'),
                            onPressed: () => unawaited(settings.resetDisplay()),
                            icon: const Icon(Icons.restart_alt, size: 17),
                            label: Text(tr('settings.reset_scale')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              Obx(
                () => settings.saveError.value.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          settings.saveError.value,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LanguageSettingsCard extends StatelessWidget {
  const _LanguageSettingsCard();

  @override
  Widget build(BuildContext context) {
    final localeService = Get.isRegistered<AppLocaleService>()
        ? Get.find<AppLocaleService>()
        : null;

    Widget buildBody(AppLanguage active) {
      return _SettingsCard(
        title: tr('settings.language_card_title'),
        hintTooltip: tr('settings.language_card_hint'),
        child: Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final lang in AppLanguage.values)
              ChoiceChip(
                key: Key('settings-language-${lang.code}'),
                avatar: Icon(
                  lang == AppLanguage.vi
                      ? Icons.translate_rounded
                      : Icons.language_rounded,
                  size: 16,
                ),
                label: Text(lang.nativeLabel),
                selected: active == lang,
                onSelected: localeService == null
                    ? null
                    : (_) => unawaited(localeService.setLanguage(lang)),
              ),
          ],
        ),
      );
    }

    if (localeService == null) {
      return buildBody(AppLanguage.vi);
    }
    return Obx(() => buildBody(localeService.language.value));
  }
}

class _GlassEffectsSettingsCard extends StatelessWidget {
  const _GlassEffectsSettingsCard();

  static String _glossDescriptor(double gloss) {
    if (gloss <= 0.15) return 'Nhám lì';
    if (gloss <= 0.45) return 'Kính mờ dịu';
    if (gloss <= 0.78) return 'Pha lê bóng nhẹ';
    return 'Bóng gương cao cấp';
  }

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    final theme = Get.find<ThemeService>();

    return _SettingsCard(
      title: tr('settings.glass_title'),
      hintTooltip: tr('settings.glass_hint'),
      child: Obx(() {
        AppLocaleService.currentLanguage;
        final pro = Get.isRegistered<ProSubscriptionService>()
            ? Get.find<ProSubscriptionService>()
            : null;
        final canCustomizeGlass = pro?.hasProVisualAccess ?? true;
        final isGlassActive =
            AppCyberTheme.paletteFor(theme.choice.value).isGlass;
        final transparency = settings.glassTransparency.value;
        final gloss = settings.glassGloss.value;
        final blur = settings.glassBlur.value;

        if (!canCustomizeGlass) {
          return _ProLockedFeatureNotice(
            message: tr('settings.glass_pro_locked'),
            onUpgrade: () => unawaited(
              showProPaywallDialog(
                context,
                requestedTheme: AppThemeChoice.glassDark,
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isGlassActive) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: AppCyberTheme.palette.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppCyberTheme.palette.accentBorder),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      Icons.auto_awesome_outlined,
                      size: 16,
                      color: AppCyberTheme.palette.accent,
                    ),
                    Text(tr('settings.glass_quick_switch')),
                    ActionChip(
                      key: const Key('quick-switch-glass-light'),
                      label: Text(AppThemeChoice.glassLight.label),
                      onPressed: () =>
                          unawaited(theme.setChoice(AppThemeChoice.glassLight)),
                    ),
                    ActionChip(
                      key: const Key('quick-switch-glass-dark'),
                      label: Text(AppThemeChoice.glassDark.label),
                      onPressed: () =>
                          unawaited(theme.setChoice(AppThemeChoice.glassDark)),
                    ),
                  ],
                ),
              ),
            ],
            _GlassTuningSlider(
              id: 'glass-transparency',
              title: tr('settings.glass_transparency'),
              valueLabel: '${(transparency * 100).round()}%',
              description: trBi(
                'Kéo cao để thấy rõ hình nền và sắc cực quang xuyên qua mặt kính.',
                'Higher values reveal more backdrop and wallpaper through the glass.',
              ),
              value: transparency,
              min: AppSettingsService.minGlassTransparency,
              max: AppSettingsService.maxGlassTransparency,
              step: 0.02,
              onChanged: settings.setGlassTransparency,
            ),
            const SizedBox(height: 10),
            _GlassTuningSlider(
              id: 'glass-gloss',
              title: tr('settings.glass_gloss'),
              valueLabel:
                  '${(gloss * 100).round()}% · ${_glossDescriptor(gloss)}',
              description: trBi(
                'Tăng độ sáng viền khúc xạ và vệt phản xạ pha lê trên mặt kính.',
                'Controls edge refraction highlights and liquid-glass sheen.',
              ),
              value: gloss,
              min: AppSettingsService.minGlassGloss,
              max: AppSettingsService.maxGlassGloss,
              step: 0.05,
              onChanged: settings.setGlassGloss,
            ),
            const SizedBox(height: 10),
            _GlassTuningSlider(
              id: 'glass-blur',
              title: tr('settings.glass_blur'),
              valueLabel: '${blur.round()} px',
              description: trBi(
                '0 px cho kính trong veo; 14–24 px cho kính mờ mịn kiểu macOS.',
                '0 px for crystal clear glass; 14–24 px for frosted macOS blur.',
              ),
              value: blur,
              min: AppSettingsService.minGlassBlur,
              max: AppSettingsService.maxGlassBlur,
              step: 2,
              onChanged: settings.setGlassBlur,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  key: const Key('glass-preset-ultra-clear'),
                  label: Text(tr('settings.glass_preset_clear')),
                  onPressed: () => unawaited(
                    Future.wait([
                      settings.setGlassTransparency(0.78),
                      settings.setGlassGloss(0.85),
                      settings.setGlassBlur(12),
                    ]),
                  ),
                ),
                ActionChip(
                  key: const Key('glass-preset-balanced'),
                  label: Text(tr('settings.glass_preset_balanced')),
                  onPressed: () => unawaited(settings.resetGlassEffects()),
                ),
                ActionChip(
                  key: const Key('glass-preset-frosted'),
                  label: Text(tr('settings.glass_preset_frosted')),
                  onPressed: () => unawaited(
                    Future.wait([
                      settings.setGlassTransparency(0.38),
                      settings.setGlassGloss(0.35),
                      settings.setGlassBlur(24),
                    ]),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('reset-glass-settings'),
                  onPressed: () => unawaited(settings.resetGlassEffects()),
                  icon: const Icon(Icons.restart_alt, size: 16),
                  label: Text(tr('settings.glass_reset')),
                ),
              ],
            ),
          ],
        );
      }),
    );
  }
}

class _GlassTuningSlider extends StatelessWidget {
  const _GlassTuningSlider({
    required this.id,
    required this.title,
    required this.valueLabel,
    required this.description,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
  });

  final String id;
  final String title;
  final String valueLabel;
  final String description;
  final double value;
  final double min;
  final double max;
  final double step;
  final Future<void> Function(double) onChanged;

  @override
  Widget build(BuildContext context) {
    final divisions = ((max - min) / step).round().clamp(1, 200);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                '$title · $valueLabel',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: description,
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ],
          ],
        ),
        Row(
          children: [
            IconButton(
              key: Key('$id-decrease'),
              tooltip: 'Giảm $title',
              onPressed: value <= min + 0.0001
                  ? null
                  : () => unawaited(onChanged((value - step).clamp(min, max))),
              icon: const Icon(Icons.remove, size: 18),
            ),
            Expanded(
              child: Slider(
                key: Key('$id-slider'),
                label: valueLabel,
                min: min,
                max: max,
                divisions: divisions,
                value: value.clamp(min, max),
                onChanged: (next) => unawaited(onChanged(next)),
              ),
            ),
            IconButton(
              key: Key('$id-increase'),
              tooltip: 'Tăng $title',
              onPressed: value >= max - 0.0001
                  ? null
                  : () => unawaited(onChanged((value + step).clamp(min, max))),
              icon: const Icon(Icons.add, size: 18),
            ),
          ],
        ),
      ],
    );
  }
}

class _WorkspaceWallpaperSettingsCard extends StatelessWidget {
  const _WorkspaceWallpaperSettingsCard();

  static const _builtinPresets = <WorkspaceWallpaperPreset>[
    WorkspaceWallpaperPreset.none,
    WorkspaceWallpaperPreset.auroraBoreal,
    WorkspaceWallpaperPreset.sunsetHorizon,
    WorkspaceWallpaperPreset.deepOcean,
    WorkspaceWallpaperPreset.cosmicNebula,
  ];

  Future<void> _pickWallpaperImage(AppSettingsService settings) async {
    final picked = await file_selector.openFile(
      acceptedTypeGroups: const [
        file_selector.XTypeGroup(
          label: 'Hình ảnh nền',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif', 'heic'],
        ),
      ],
    );
    if (picked == null || picked.path.trim().isEmpty) return;
    await settings.setCustomWallpaper(picked.path);
  }

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    final palette = AppCyberTheme.palette;

    return _SettingsCard(
      title: tr('settings.wallpaper_title'),
      hintTooltip: tr('settings.wallpaper_hint'),
      child: Obx(() {
        AppLocaleService.currentLanguage;
        final pro = Get.isRegistered<ProSubscriptionService>()
            ? Get.find<ProSubscriptionService>()
            : null;
        final canCustomizeWallpaper = pro?.hasProVisualAccess ?? true;
        if (!canCustomizeWallpaper) {
          return _ProLockedFeatureNotice(
            message: tr('settings.wallpaper_pro_locked'),
            onUpgrade: () => unawaited(
              showProPaywallDialog(
                context,
                requestedTheme: AppThemeChoice.glassLight,
              ),
            ),
          );
        }

        final activePreset = settings.wallpaperPreset.value;
        final customPath = settings.wallpaperPath.value.trim();
        final hasCustomFile =
            customPath.isNotEmpty && File(customPath).existsSync();
        final dim = settings.wallpaperDim.value;
        final blur = settings.wallpaperBlur.value;
        final hasActiveWallpaper =
            activePreset != WorkspaceWallpaperPreset.none &&
            (activePreset != WorkspaceWallpaperPreset.custom || hasCustomFile);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final preset in _builtinPresets)
                  _WallpaperPresetTile(
                    preset: preset,
                    selected: activePreset == preset,
                    isDark: palette.isDark,
                    onTap: () => unawaited(settings.setWallpaperPreset(preset)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  key: const Key('pick-wallpaper-image'),
                  onPressed: () => unawaited(_pickWallpaperImage(settings)),
                  icon: const Icon(Icons.wallpaper_outlined, size: 17),
                  label: Text(
                    hasCustomFile
                        ? tr('settings.wallpaper_change')
                        : tr('settings.wallpaper_pick'),
                  ),
                ),
                if (hasCustomFile) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: palette.panelStrong.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: activePreset == WorkspaceWallpaperPreset.custom
                            ? palette.accent
                            : palette.line,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.file(
                            File(customPath),
                            width: 44,
                            height: 28,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.broken_image_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: Text(
                            p.basename(customPath),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppCyberTheme.uiTextStyle(
                              size: 11.8,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (activePreset != WorkspaceWallpaperPreset.custom) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => unawaited(
                              settings.setWallpaperPreset(
                                WorkspaceWallpaperPreset.custom,
                              ),
                            ),
                            child: const Text('Dùng ảnh này'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (hasActiveWallpaper || customPath.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('clear-wallpaper-image'),
                    onPressed: () => unawaited(settings.clearWallpaper()),
                    icon: const Icon(Icons.hide_image_outlined, size: 16),
                    label: Text(tr('settings.wallpaper_clear')),
                  ),
              ],
            ),
            if (hasActiveWallpaper) ...[
              const SizedBox(height: 14),
              _GlassTuningSlider(
                id: 'wallpaper-dim',
                title: tr('settings.wallpaper_dim'),
                valueLabel: '${(dim * 100).round()}%',
                description: trBi(
                  'Phủ lớp dịu lên hình nền để chữ và nút luôn dễ đọc.',
                  'Dims the wallpaper slightly so text and controls stay crisp.',
                ),
                value: dim,
                min: AppSettingsService.minWallpaperDim,
                max: AppSettingsService.maxWallpaperDim,
                step: 0.05,
                onChanged: settings.setWallpaperDim,
              ),
              const SizedBox(height: 8),
              _GlassTuningSlider(
                id: 'wallpaper-blur',
                title: tr('settings.wallpaper_blur'),
                valueLabel: '${blur.round()} px',
                description: trBi(
                  'Làm mờ nhẹ ảnh nền phía sau.',
                  'Softly blurs the backdrop image itself.',
                ),
                value: blur,
                min: AppSettingsService.minWallpaperBlur,
                max: AppSettingsService.maxWallpaperBlur,
                step: 1,
                onChanged: settings.setWallpaperBlur,
              ),
            ],
          ],
        );
      }),
    );
  }
}

class _WallpaperPresetTile extends StatelessWidget {
  const _WallpaperPresetTile({
    required this.preset,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  final WorkspaceWallpaperPreset preset;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('wallpaper-preset-${preset.name}'),
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 118,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected
                ? palette.accent.withValues(alpha: 0.14)
                : palette.panelStrong.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? palette.accent : palette.line,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: SizedBox(
                  height: 46,
                  width: double.infinity,
                  child: preset == WorkspaceWallpaperPreset.none
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: palette.backdropGradient,
                            ),
                          ),
                          child: Center(
                            child: Icon(
                              Icons.block_outlined,
                              size: 18,
                              color: AppCyberTheme.textMuted,
                            ),
                          ),
                        )
                      : CustomPaint(
                          painter: WorkspaceWallpaperPainter(
                            preset: preset,
                            isDark: isDark,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      preset.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.2,
                        weight: selected ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 14,
                      color: palette.accent,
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

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.choice,
    required this.selected,
    required this.onTap,
    this.locked = false,
  });

  final AppThemeChoice choice;
  final bool selected;
  final VoidCallback onTap;
  final bool locked;

  AppPalette get _previewPalette => AppCyberTheme.paletteFor(choice);

  @override
  Widget build(BuildContext context) {
    final preview = _previewPalette;
    final activePalette = AppCyberTheme.palette;
    final cardRadius = activePalette.isClay
        ? 15.0
        : (activePalette.isGlass ? 13.0 : 10.0);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('settings-theme-${choice.name}'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 162,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: selected
                ? activePalette.accent.withValues(alpha: 0.14)
                : ((activePalette.isClay || activePalette.isGlass)
                    ? activePalette.panelStrong
                    : AppCyberTheme.panelBackgroundStrong.withValues(
                        alpha: 0.45,
                      )),
            borderRadius: BorderRadius.circular(cardRadius),
            border: activePalette.isClay && !selected
                ? null
                : Border.all(
                    color: selected
                        ? activePalette.accent
                        : (activePalette.isGlass
                            ? activePalette.glassRimTop.withValues(
                                alpha: activePalette.isDark ? 0.28 : 0.85,
                              )
                            : activePalette.line),
                    width: selected ? 1.5 : 1,
                  ),
            boxShadow: activePalette.isClay
                ? buildClayBoxShadows(
                    activePalette,
                    active: selected,
                    compact: true,
                  )
                : (activePalette.isGlass
                    ? buildGlassBoxShadows(
                        activePalette,
                        active: selected,
                        compact: true,
                      )
                    : const []),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Mini palette preview window
              ClipRRect(
                borderRadius: BorderRadius.circular(
                  preview.isClay ? 11 : (preview.isGlass ? 10 : 7),
                ),
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: (preview.isClay || preview.isGlass)
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: preview.backdropGradient,
                          )
                        : null,
                    color: (preview.isClay || preview.isGlass)
                        ? null
                        : preview.base,
                    borderRadius: BorderRadius.circular(
                      preview.isClay ? 11 : (preview.isGlass ? 10 : 7),
                    ),
                    border: Border.all(
                      color: preview.isGlass
                          ? preview.glassRimTop
                          : (preview.isClay
                              ? preview.cardBorder
                              : preview.line),
                    ),
                  ),
                  child: Stack(
                    children: [
                      if (preview.isGlass) ...[
                        Positioned(
                          left: -8,
                          top: -10,
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  preview.glassOrbPrimary.withValues(
                                    alpha: 0.72,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: -6,
                          bottom: -10,
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(
                                colors: [
                                  preview.glassOrbSecondary.withValues(
                                    alpha: 0.72,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: Row(
                          children: [
                            Container(
                              width: 14,
                              decoration: BoxDecoration(
                                color: preview.panelStrong,
                                borderRadius: BorderRadius.circular(
                                  preview.isClay
                                      ? 6
                                      : (preview.isGlass ? 5 : 4),
                                ),
                                border: Border.all(
                                  color: preview.isGlass
                                      ? preview.glassRimTop
                                      : (preview.isClay
                                          ? preview.cardBorder
                                          : preview.line),
                                ),
                                boxShadow: preview.isClay
                                    ? [
                                        BoxShadow(
                                          color: preview.clayShadowDark,
                                          blurRadius: 5,
                                          offset: const Offset(0, 2),
                                        ),
                                      ]
                                    : const [],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  gradient: preview.isClay
                                      ? LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            preview.claySurfaceTop,
                                            preview.claySurfaceBottom,
                                          ],
                                        )
                                      : null,
                                  color: preview.isClay ? null : preview.panel,
                                  borderRadius: BorderRadius.circular(
                                    preview.isClay
                                        ? 9
                                        : (preview.isGlass ? 7 : 5),
                                  ),
                                  border: Border.all(
                                    color: preview.isGlass
                                        ? preview.glassRimTop
                                        : (preview.isClay
                                            ? preview.cardBorder
                                            : preview.line),
                                  ),
                                  boxShadow: preview.isClay
                                      ? [
                                          BoxShadow(
                                            color: preview.clayShadowDark,
                                            blurRadius: 7,
                                            offset: const Offset(0, 3),
                                          ),
                                          BoxShadow(
                                            color: preview.clayShadowLight,
                                            blurRadius: 4,
                                            offset: const Offset(-1, -1),
                                          ),
                                        ]
                                      : const [],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      height: 6,
                                      width: 56,
                                      decoration: BoxDecoration(
                                        color: preview.textPrimary.withValues(
                                          alpha: 0.85,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        Container(
                                          height: 10,
                                          width: 28,
                                          decoration: BoxDecoration(
                                            color: preview.accent,
                                            borderRadius: BorderRadius.circular(
                                              (preview.isClay ||
                                                      preview.isGlass)
                                                  ? 999
                                                  : 3,
                                            ),
                                            boxShadow: preview.isClay
                                                ? [
                                                    BoxShadow(
                                                      color: preview.accent
                                                          .withValues(
                                                            alpha: 0.45,
                                                          ),
                                                      blurRadius: 4,
                                                      offset: const Offset(
                                                        0,
                                                        2,
                                                      ),
                                                    ),
                                                  ]
                                                : const [],
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Container(
                                          height: 10,
                                          width: 22,
                                          decoration: BoxDecoration(
                                            color:
                                                (preview.isClay ||
                                                    preview.isGlass)
                                                ? preview.accentAlt
                                                : preview.success,
                                            borderRadius: BorderRadius.circular(
                                              (preview.isClay ||
                                                      preview.isGlass)
                                                  ? 999
                                                  : 3,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (preview.isProBasic)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: preview.accent,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'BASIC',
                              style: TextStyle(
                                fontSize: 8.2,
                                fontWeight: FontWeight.w800,
                                color: preview.isDark
                                    ? const Color(0xFF09090B)
                                    : Colors.white,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                      if (preview.isClay || preview.isGlass)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [preview.accent, preview.accentAlt],
                              ),
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.22),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: Text(
                              preview.isClay ? '3D' : 'GLASS',
                              style: TextStyle(
                                fontSize: preview.isClay ? 9.0 : 8.2,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ),
                      if (locked)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Icon(
                              Icons.lock_rounded,
                              size: 11,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    choice.icon,
                    size: 15,
                    color: selected
                        ? activePalette.accent
                        : AppCyberTheme.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      choice.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.8,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (choice.isPro) ...[
                    ProBadge(compact: true, locked: locked),
                    const SizedBox(width: 3),
                  ],
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 15,
                      color: activePalette.accent,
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

class _ProLockedFeatureNotice extends StatelessWidget {
  const _ProLockedFeatureNotice({
    required this.message,
    required this.onUpgrade,
  });

  final String message;
  final VoidCallback onUpgrade;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
        ),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ProBadge(locked: true),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(
                  message,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
              ),
            ],
          ),
          FilledButton.icon(
            onPressed: onUpgrade,
            icon: const Icon(Icons.workspace_premium_rounded, size: 16),
            label: Text(tr('pro.unlock_cta')),
          ),
        ],
      ),
    );
  }
}

class _BillingSettingsSection extends StatefulWidget {
  const _BillingSettingsSection();

  @override
  State<_BillingSettingsSection> createState() =>
      _BillingSettingsSectionState();
}

class _BillingSettingsSectionState extends State<_BillingSettingsSection> {
  final _redeemController = TextEditingController();
  final _keyNoteController = TextEditingController();
  final _grantUserIdController = TextEditingController();
  final _grantNoteController = TextEditingController();
  final _accountNumberController = TextEditingController();
  final _accountNameController = TextEditingController();
  final _supportController = TextEditingController();

  String _createKeyPlanId = 'pro_yearly';
  String _grantPlanId = 'pro_lifetime';
  String _selectedBankBin = VietQrBankOption.popularBanks.first.bin;
  String? _lastCreatedCode;
  bool _paymentFormInitialized = false;

  ProSubscriptionService? get _pro => Get.isRegistered<ProSubscriptionService>()
      ? Get.find<ProSubscriptionService>()
      : null;

  @override
  void initState() {
    super.initState();
    final pro = _pro;
    if (pro != null) {
      _syncPaymentForm(pro.paymentConfig.value);
      if (pro.isProAdmin && pro.dataSource != null) {
        unawaited(pro.loadAdminKeys());
      }
    }
  }

  void _syncPaymentForm(VietQrPaymentConfig cfg) {
    if (_paymentFormInitialized) return;
    _paymentFormInitialized = true;
    if (cfg.bankBin.isNotEmpty) {
      _selectedBankBin = cfg.bankBin;
    }
    _accountNumberController.text = cfg.accountNumber;
    _accountNameController.text = cfg.accountName;
    _supportController.text = cfg.supportContact;
  }

  @override
  void dispose() {
    _redeemController.dispose();
    _keyNoteController.dispose();
    _grantUserIdController.dispose();
    _grantNoteController.dispose();
    _accountNumberController.dispose();
    _accountNameController.dispose();
    _supportController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pro = _pro;
    if (pro == null) {
      return const _SettingsCard(
        title: 'Gói Pro & Thanh toán',
        child: Text(
          'Dịch vụ AMC Pro chưa được kích hoạt trong phiên chạy độc lập này.',
        ),
      );
    }

    final palette = AppCyberTheme.palette;
    return Obx(() {
      final isPro = pro.isPro;
      final isAdmin = pro.isProAdmin;
      final entitlement = pro.entitlement.value;
      final status = pro.statusMessage.value;
      final err = pro.errorMessage.value;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ProMemberCard(
            email: pro.currentEmail,
            entitlement: entitlement,
            isPro: isPro,
            isAdmin: isAdmin,
            isRefreshing: pro.isLoading.value,
            onRefreshTap: () => unawaited(pro.refreshFromServer()),
            onUpgradeTap: () => unawaited(showProPaywallDialog(context)),
          ),
          if (status.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              status,
              style: AppCyberTheme.uiTextStyle(
                size: 12,
                color: palette.success,
                weight: FontWeight.w600,
              ),
            ),
          ],
          if (err.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              err,
              style: AppCyberTheme.uiTextStyle(
                size: 12,
                color: palette.danger,
              ),
            ),
          ],
          const SizedBox(height: 16),
          _SettingsCard(
            title: 'Kích hoạt bằng Mã License Pro',
            hintTooltip: 'Nhập mã AMC-PRO-XXXX-XXXX-XXXX để mở khóa Pro.',
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('billing-redeem-input'),
                    controller: _redeemController,
                    textCapitalization: TextCapitalization.characters,
                    style: AppCyberTheme.dataTextStyle(
                      size: 12.8,
                      weight: FontWeight.w700,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'AMC-PRO-XXXX-XXXX-XXXX',
                      prefixIcon: Icon(Icons.vpn_key_outlined, size: 17),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const Key('billing-redeem-btn'),
                  onPressed: pro.isRedeeming.value
                      ? null
                      : () async {
                          final ok = await pro.redeemLicenseKey(
                            _redeemController.text,
                          );
                          if (ok) _redeemController.clear();
                        },
                  icon: const Icon(Icons.check_circle_outline, size: 17),
                  label: const Text('Kích hoạt'),
                ),
                if (!isPro) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(showProPaywallDialog(context)),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 17),
                    label: const Text('Mua qua VietQR'),
                  ),
                ],
              ],
            ),
          ),
          if (isAdmin) ...[
            const SizedBox(height: 16),
            _buildAdminKeyGeneratorCard(pro, palette),
            const SizedBox(height: 16),
            _buildAdminDirectGrantCard(pro),
            const SizedBox(height: 16),
            _buildAdminVietQrConfigCard(pro),
          ],
        ],
      );
    });
  }

  Widget _buildAdminKeyGeneratorCard(
    ProSubscriptionService pro,
    AppPalette palette,
  ) {
    return _SettingsCard(
      title: 'Owner · Phát hành Mã kích hoạt Pro',
      hintTooltip: 'Tạo mã dùng 1 lần để gửi khách sau khi chuyển khoản.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _createKeyPlanId,
                  decoration: const InputDecoration(labelText: 'Gói Pro'),
                  items: const [
                    DropdownMenuItem(
                      value: 'pro_monthly',
                      child: Text(
                        'Pro Tháng (30 ngày)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'pro_yearly',
                      child: Text(
                        'Pro Năm (365 ngày)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'pro_lifetime',
                      child: Text(
                        'Pro Trọn đời',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _createKeyPlanId = value);
                  },
                ),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  controller: _keyNoteController,
                  decoration: const InputDecoration(
                    labelText: 'Ghi chú (tên khách / mã GD)',
                  ),
                ),
              ),
              FilledButton.icon(
                key: const Key('admin-create-pro-key'),
                onPressed: pro.isAdminBusy.value
                    ? null
                    : () async {
                        final created = await pro.createAdminLicenseKey(
                          planId: _createKeyPlanId,
                          note: _keyNoteController.text,
                        );
                        if (created?.rawCode != null && mounted) {
                          setState(() => _lastCreatedCode = created!.rawCode);
                          _keyNoteController.clear();
                        }
                      },
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Tạo mã mới'),
              ),
              OutlinedButton.icon(
                onPressed: pro.isAdminBusy.value
                    ? null
                    : () => unawaited(pro.loadAdminKeys()),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Tải danh sách'),
              ),
            ],
          ),
          if (_lastCreatedCode != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: palette.successSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.successBorder),
              ),
              child: Row(
                children: [
                  Icon(Icons.key_rounded, size: 17, color: palette.success),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      _lastCreatedCode!,
                      style: AppCyberTheme.dataTextStyle(
                        size: 13.2,
                        weight: FontWeight.w800,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(
                      Clipboard.setData(ClipboardData(text: _lastCreatedCode!)),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('Sao chép mã'),
                  ),
                ],
              ),
            ),
          ],
          if (pro.adminKeys.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final key in pro.adminKeys.take(15))
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: palette.panelStrong.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.line),
                ),
                child: Row(
                  children: [
                    Text(
                      key.codePrefix,
                      style: AppCyberTheme.dataTextStyle(
                        size: 11.6,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        [
                          ProPlanOffer.byId(key.planId).title,
                          if (key.note.isNotEmpty) key.note,
                          if (key.isRedeemed && key.redeemedByEmail.isNotEmpty)
                            'Đã dùng: ${key.redeemedByEmail}',
                          if (key.isRevoked) 'Đã thu hồi',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.4,
                          color: AppCyberTheme.textMuted,
                        ),
                      ),
                    ),
                    if (key.isActive)
                      TextButton(
                        onPressed: pro.isAdminBusy.value
                            ? null
                            : () => unawaited(pro.revokeAdminLicenseKey(key.id)),
                        child: Text(
                          'Thu hồi',
                          style: TextStyle(color: palette.danger),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildAdminDirectGrantCard(ProSubscriptionService pro) {
    return _SettingsCard(
      title: 'Owner · Cấp / Thu hồi Pro theo ID',
      hintTooltip:
          'Người nhận có thể lấy ID trong Cài đặt → Bảo mật → Tài khoản AMC.',
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              key: const Key('admin-grant-user-id-input'),
              controller: _grantUserIdController,
              decoration: const InputDecoration(labelText: 'ID tài khoản AMC'),
            ),
          ),
          SizedBox(
            width: 210,
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _grantPlanId,
              decoration: const InputDecoration(labelText: 'Quyền'),
              items: const [
                DropdownMenuItem(
                  value: 'pro_monthly',
                  child: Text(
                    'Pro Tháng (30 ngày)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'pro_yearly',
                  child: Text(
                    'Pro Năm (365 ngày)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'pro_lifetime',
                  child: Text('Pro Trọn đời', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem(
                  value: 'free',
                  child: Text(
                    'Thu hồi về Free',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _grantPlanId = value);
              },
            ),
          ),
          SizedBox(
            width: 180,
            child: TextField(
              controller: _grantNoteController,
              decoration: const InputDecoration(labelText: 'Ghi chú'),
            ),
          ),
          FilledButton.icon(
            key: const Key('admin-grant-submit'),
            onPressed: pro.isAdminBusy.value
                ? null
                : () async {
                    final ok = await pro.grantProToUser(
                      userId: _grantUserIdController.text,
                      planId: _grantPlanId,
                      note: _grantNoteController.text,
                    );
                    if (ok) {
                      _grantUserIdController.clear();
                      _grantNoteController.clear();
                    }
                  },
            icon: const Icon(Icons.verified_user_outlined, size: 17),
            label: const Text('Cập nhật Pro'),
          ),
        ],
      ),
    );
  }

  Widget _buildAdminVietQrConfigCard(ProSubscriptionService pro) {
    final selectedBank = VietQrBankOption.popularBanks.firstWhere(
      (b) => b.bin == _selectedBankBin,
      orElse: () => VietQrBankOption.popularBanks.first,
    );

    return _SettingsCard(
      title: 'Owner · Cấu hình nhận tiền VietQR',
      hintTooltip: 'Hiển thị thành mã QR chuyển khoản trong hộp thoại Pro.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: selectedBank.bin,
                  decoration: const InputDecoration(labelText: 'Ngân hàng'),
                  items: [
                    for (final bank in VietQrBankOption.popularBanks)
                      DropdownMenuItem(
                        value: bank.bin,
                        child: Text(
                          '${bank.shortName} · ${bank.fullName}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _selectedBankBin = value);
                  },
                ),
              ),
              SizedBox(
                width: 200,
                child: TextField(
                  key: const Key('admin-vietqr-account-number'),
                  controller: _accountNumberController,
                  decoration: const InputDecoration(labelText: 'Số tài khoản'),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  key: const Key('admin-vietqr-account-name'),
                  controller: _accountNameController,
                  decoration: const InputDecoration(labelText: 'Tên chủ TK'),
                ),
              ),
              SizedBox(
                width: 220,
                child: TextField(
                  controller: _supportController,
                  decoration: const InputDecoration(
                    labelText: 'Liên hệ hỗ trợ (Zalo / Telegram)',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('admin-save-vietqr-config'),
            onPressed: pro.isAdminBusy.value
                ? null
                : () => unawaited(
                    pro.saveVietQrPaymentConfig(
                      VietQrPaymentConfig(
                        bankBin: selectedBank.bin,
                        bankShortName: selectedBank.shortName,
                        accountNumber: _accountNumberController.text.trim(),
                        accountName: _accountNameController.text.trim(),
                        supportContact: _supportController.text.trim(),
                      ),
                    ),
                  ),
            icon: const Icon(Icons.save_outlined, size: 17),
            label: const Text('Lưu cấu hình VietQR'),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceSettingsSection extends StatelessWidget {
  const _WorkspaceSettingsSection({required this.availableTools});

  final List<SettingsPinnedToolOption> availableTools;

  @override
  Widget build(BuildContext context) {
    final shell = Get.find<AppShellController>();
    final palette = AppCyberTheme.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsCard(
          title: tr('settings.layout_title'),
          child: Obx(
            () => Column(
              children: [
                Tooltip(
                  message: trBi(
                    'Hiện tên đầy đủ (216px) thay vì thu gọn (86px).',
                    'Show full labels (216px) instead of compact rail (86px).',
                  ),
                  child: SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('settings.expand_sidebar')),
                    value: shell.isSidebarExpanded.value,
                    onChanged: shell.setSidebarExpanded,
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('settings.show_projects_col')),
                  value: shell.isProjectPanelVisible.value,
                  onChanged: shell.setProjectPanelVisible,
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('settings.show_options_col')),
                  value: shell.isOptionsPanelVisible.value,
                  onChanged: shell.setOptionsPanelVisible,
                ),
              ],
            ),
          ),
        ),
        if (availableTools.isNotEmpty) ...[
          const SizedBox(height: 16),
          _SettingsCard(
            title: tr('settings.pinned_tools_title'),
            hintTooltip: trBi(
              'Ghim tối đa ${AppShellController.maxPinnedTools} công cụ lên thanh trái.',
              'Pin up to ${AppShellController.maxPinnedTools} tools to the left rail.',
            ),
            child: Obx(() {
              AppLocaleService.currentLanguage;
              final pinnedIds = shell.pinnedToolIds.toList(growable: false);
              final byId = {for (final t in availableTools) t.id: t};
              final pinnedTools = [
                for (final id in pinnedIds)
                  if (byId.containsKey(id)) byId[id]!,
              ];
              final unpinnedTools = availableTools
                  .where((t) => !pinnedIds.contains(t.id))
                  .toList(growable: false);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('settings.pinned_count', {
                      'count': pinnedTools.length,
                      'max': AppShellController.maxPinnedTools,
                    }),
                    style: AppCyberTheme.dataTextStyle(
                      size: 10.8,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < pinnedTools.length; i++) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppCyberTheme.panelBackgroundStrong.withValues(
                          alpha: 0.55,
                        ),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: palette.line),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            pinnedTools[i].icon,
                            size: 17,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              pinnedTools[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppCyberTheme.uiTextStyle(
                                size: 12.2,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Đưa lên trên',
                            visualDensity: VisualDensity.compact,
                            onPressed: i == 0
                                ? null
                                : () => unawaited(
                                    shell.movePinnedTool(pinnedTools[i].id, -1),
                                  ),
                            icon: const Icon(
                              Icons.arrow_upward_rounded,
                              size: 16,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Đưa xuống dưới',
                            visualDensity: VisualDensity.compact,
                            onPressed: i == pinnedTools.length - 1
                                ? null
                                : () => unawaited(
                                    shell.movePinnedTool(pinnedTools[i].id, 1),
                                  ),
                            icon: const Icon(
                              Icons.arrow_downward_rounded,
                              size: 16,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Bỏ ghim',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => unawaited(
                              shell.togglePinTool(pinnedTools[i].id),
                            ),
                            icon: const Icon(Icons.close_rounded, size: 16),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (unpinnedTools.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Công cụ khác (bấm để ghim thêm)',
                      style: AppCyberTheme.dataTextStyle(
                        size: 10.8,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tool in unpinnedTools)
                          ActionChip(
                            avatar: Icon(tool.icon, size: 16),
                            label: Text(tool.title),
                            onPressed: () =>
                                unawaited(shell.togglePinTool(tool.id)),
                          ),
                      ],
                    ),
                  ],
                ],
              );
            }),
          ),
        ],
      ],
    );
  }
}

class _SecuritySettingsSection extends StatelessWidget {
  const _SecuritySettingsSection();

  @override
  Widget build(BuildContext context) {
    final hasWindowsAutoStart = WindowsAutoStartService().isSupported;
    final hasAppLock = Get.isRegistered<AppLockService>();
    final auth = Get.isRegistered<AuthService>()
        ? Get.find<AuthService>()
        : null;
    final account = auth?.profile.value;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsCard(
          title: tr('settings.tab_security_title'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 18,
                color: AppCyberTheme.palette.success,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(tr('settings.tab_security_body'))),
            ],
          ),
        ),
        if (isMacStoreBuild) ...[
          const SizedBox(height: 16),
          _SettingsCard(
            title: trBi('Quyền riêng tư', 'Privacy'),
            child: const PrivacyPolicyLink(key: Key('security-privacy-policy')),
          ),
        ],
        if (hasWindowsAutoStart) ...[
          const SizedBox(height: 16),
          _SettingsCard(
            title: tr('settings.autostart_title'),
            child: const _SettingsAutoStartTile(),
          ),
        ],
        if (hasAppLock) ...[
          const SizedBox(height: 16),
          _SettingsCard(
            title: tr('settings.applock_title'),
            child: const _SettingsAppLockBody(),
          ),
        ],
        if (auth != null && account != null && auth.isAuthenticated) ...[
          const SizedBox(height: 16),
          _SettingsCard(
            title: trBi('Tài khoản AMC', 'AMC account'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  '${trBi('ID tài khoản', 'Account ID')}: ${account.uid}',
                ),
                const SizedBox(height: 8),
                AccountDeletionButton(auth: auth),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _AnalyticsSettingsSection extends StatelessWidget {
  const _AnalyticsSettingsSection();

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    if (!Get.isRegistered<FeatureAnalyticsService>()) {
      return const _SettingsCard(
        title: 'Thống kê sử dụng',
        child: Text(
          'Backend AMC chưa được cấu hình trên phiên này nên không bật thống kê sử dụng.',
        ),
      );
    }

    final analytics = Get.find<FeatureAnalyticsService>();
    return _SettingsCard(
      title: tr('settings.analytics_title'),
      hintTooltip: trBi(
        'Chỉ gửi số lượt dùng ẩn danh, không gửi nội dung file hay token.',
        'Sends anonymous feature counts only; never file contents or tokens.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Obx(
            () => Tooltip(
              message: trBi(
                'Tắt sẽ xoá hàng đợi sự kiện chưa gửi trên máy này.',
                'Turning off clears queued unsent events on this device.',
              ),
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('settings.analytics_share')),
                value: settings.analyticsEnabled.value,
                onChanged: settings.setAnalyticsEnabled,
              ),
            ),
          ),
          if (!analytics.production)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Bản debug/test không gửi thống kê production.',
                style: AppCyberTheme.uiTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ),
          Obx(() {
            final checking = analytics.checkingAccess.value;
            final message = analytics.accessMessage.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (analytics.canView.value)
                      FilledButton.tonalIcon(
                        onPressed: () =>
                            unawaited(showFeatureAnalytics(context)),
                        icon: const Icon(Icons.insights_outlined),
                        label: const Text('Mở thống kê sử dụng'),
                      ),
                    OutlinedButton.icon(
                      onPressed: checking
                          ? null
                          : () => unawaited(
                              analytics.refreshAccess(userInitiated: true),
                            ),
                      icon: checking
                          ? const SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.verified_user_outlined, size: 16),
                      label: Text(
                        checking
                            ? 'Đang kiểm tra…'
                            : 'Kiểm tra quyền dashboard',
                      ),
                    ),
                  ],
                ),
                if (message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    message,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: analytics.canView.value
                          ? null
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (analytics.status.value.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(analytics.status.value),
                ],
                if (analytics.dropped.value + analytics.rejected.value > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Sự kiện bỏ qua trên máy: ${analytics.dropped.value}; '
                    'server từ chối: ${analytics.rejected.value}',
                  ),
                ],
              ],
            );
          }),
        ],
      ),
    );
  }
}

class _SettingsScaleControl extends StatelessWidget {
  const _SettingsScaleControl({
    required this.id,
    required this.title,
    required this.description,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String id, title, description;
  final double value, min, max;
  final Future<void> Function(double) onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Flexible(
            child: Text(
              '$title · ${(value * 100).round()}%',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: description,
              child: Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: AppCyberTheme.textMuted,
              ),
            ),
          ],
        ],
      ),
      Row(
        children: [
          IconButton(
            key: Key('$id-scale-decrease'),
            tooltip: 'Thu nhỏ $title',
            onPressed: value <= min
                ? null
                : () => unawaited(
                    onChanged(((value - 0.05) * 100).round() / 100),
                  ),
            icon: const Icon(Icons.remove),
          ),
          Expanded(
            child: Slider(
              key: Key('$id-scale-slider'),
              label: '${(value * 100).round()}%',
              min: min,
              max: max,
              divisions: ((max - min) / 0.05).round(),
              value: value,
              onChanged: (next) => unawaited(onChanged(next)),
            ),
          ),
          IconButton(
            key: Key('$id-scale-increase'),
            tooltip: 'Phóng to $title',
            onPressed: value >= max
                ? null
                : () => unawaited(
                    onChanged(((value + 0.05) * 100).round() / 100),
                  ),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    ],
  );
}

class _SettingsAutoStartTile extends StatefulWidget {
  const _SettingsAutoStartTile();

  @override
  State<_SettingsAutoStartTile> createState() => _SettingsAutoStartTileState();
}

class _SettingsAutoStartTileState extends State<_SettingsAutoStartTile> {
  final _service = WindowsAutoStartService();
  late bool _enabled = _service.isEnabled();
  bool _busy = false;
  String _error = '';

  Future<void> _apply(bool value) async {
    setState(() => _busy = true);
    try {
      await _service.setEnabled(value);
      _error = '';
    } catch (error) {
      _error = 'Không đổi được: $error';
    }
    if (!mounted) return;
    setState(() {
      _enabled = _service.isEnabled();
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('Tự khởi động cùng Windows'),
    subtitle: Text(
      _error.isNotEmpty
          ? _error
          : 'Giúp điện thoại kết nối lại sau khi máy tính khởi động lại.',
    ),
    value: _enabled,
    onChanged: _busy ? null : (value) => unawaited(_apply(value)),
  );
}

class _SettingsAppLockBody extends StatelessWidget {
  const _SettingsAppLockBody();

  @override
  Widget build(BuildContext context) {
    final service = Get.find<AppLockService>();
    return Obx(() {
      final usable = service.availability.value.usable;
      return Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hỏi sinh trắc học khi mở app'),
            subtitle: Text(
              usable
                  ? 'Khóa lại sau ${service.settings.value.graceSeconds} giây kể từ khi thoát ra nền.'
                  : 'Máy chưa đăng ký khuôn mặt, vân tay hay mã PIN.',
            ),
            value: service.settings.value.enabled && usable,
            onChanged: usable && !service.isPrompting.value
                ? (value) => unawaited(service.setEnabled(value))
                : null,
          ),
          if (service.settings.value.enabled && usable)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hỏi lại khi tắt hoặc khởi động lại máy'),
              subtitle: const Text('Mở khóa Windows luôn hỏi, không tắt được.'),
              value: service.settings.value.protectSensitiveActions,
              onChanged: service.isPrompting.value
                  ? null
                  : (value) =>
                        unawaited(service.setProtectSensitiveActions(value)),
            ),
          if (service.status.value.isNotEmpty)
            Text(
              service.status.value,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      );
    });
  }
}
