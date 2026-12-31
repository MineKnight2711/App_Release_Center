import 'dart:async';
import '../controllers/app_shell_controller.dart';
import '../modules/analytics/feature_analytics_service.dart';
import '../modules/analytics/analytics_view.dart';

import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/app_lock_service.dart';
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/pro_subscription_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/services/windows_auto_start_service.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:app_management_center/app/views/pro_badge.dart';
import 'package:app_management_center/app/views/pro_paywall_dialog.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

Future<void> showAppSettings(
  BuildContext context, {
  ShellSettingsSection? section,
}) {
  if (Get.isRegistered<AppShellController>()) {
    final shell = Get.find<AppShellController>();
    if (shell.workspace.value == ShellWorkspace.settings && section == null) {
      shell.returnToPreviousWorkspace();
    } else {
      shell.openSettings(section: section);
    }
    return Future.value();
  }
  return showDialog<void>(
    context: context,
    builder: (_) => const AppSettingsDialog(),
  );
}

class AppSettingsButton extends StatelessWidget {
  const AppSettingsButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<AppShellController>()) {
      return IconButton(
        key: const Key('open-app-settings'),
        tooltip: 'Cài đặt',
        onPressed: () => unawaited(showAppSettings(context)),
        icon: const Icon(Icons.settings_outlined),
      );
    }
    final shell = Get.find<AppShellController>();
    return Obx(() {
      final active = shell.workspace.value == ShellWorkspace.settings;
      final palette = AppCyberTheme.palette;
      return Tooltip(
        message: active ? 'Đóng Cài đặt' : 'Cài đặt',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const Key('open-app-settings'),
            borderRadius: BorderRadius.circular(palette.controlRadius),
            onTap: () => unawaited(showAppSettings(context)),
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (palette.isClay || palette.isGlass)
                    ? (active
                        ? Color.alphaBlend(
                            palette.accent.withValues(
                              alpha: palette.isDark ? 0.22 : 0.14,
                            ),
                            palette.panelStrong,
                          )
                        : palette.panelStrong)
                    : (active
                        ? palette.accent.withValues(alpha: 0.16)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(palette.controlRadius),
                border: palette.isClay
                    ? (active
                        ? Border.all(
                            color: palette.accent.withValues(alpha: 0.55),
                          )
                        : null)
                    : Border.all(
                        color: active
                            ? palette.accent.withValues(alpha: 0.55)
                            : (palette.isGlass
                                ? palette.glassRimTop.withValues(
                                    alpha: palette.isDark ? 0.26 : 0.82,
                                  )
                                : palette.line.withValues(alpha: 0.7)),
                      ),
                boxShadow: palette.isClay
                    ? buildClayBoxShadows(
                        palette,
                        active: active,
                        compact: true,
                      )
                    : (palette.isGlass
                        ? buildGlassBoxShadows(
                            palette,
                            active: active,
                            compact: true,
                          )
                        : const []),
              ),
              child: Icon(
                active ? Icons.settings_rounded : Icons.settings_outlined,
                size: 17,
                color: active ? palette.accent : AppCyberTheme.textMuted,
              ),
            ),
          ),
        ),
      );
    });
  }
}

class AppSettingsDialog extends StatelessWidget {
  const AppSettingsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<AppSettingsService>();
    final theme = Get.find<ThemeService>();
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.settings_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Cài đặt',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (Get.isRegistered<FeatureAnalyticsService>()) ...[
                      const _SettingsHeading('Thống kê sử dụng'),
                      Obx(
                        () => SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Chia sẻ thống kê sử dụng'),
                          subtitle: const Text(
                            'Gửi số lượt dùng và kết quả thao tác để cải tiến AMC. Không gửi nội dung file, token hay dữ liệu dự án. Tắt sẽ xóa hàng đợi chưa gửi trên máy này.',
                          ),
                          value: settings.analyticsEnabled.value,
                          onChanged: settings.setAnalyticsEnabled,
                        ),
                      ),
                      if (!Get.find<FeatureAnalyticsService>().production)
                        const Text(
                          'Bản debug/test không gửi thống kê production.',
                        ),
                      Obx(() {
                        final analytics = Get.find<FeatureAnalyticsService>();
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
                                    onPressed: () {
                                      final navigator = Navigator.of(context);
                                      navigator.pop();
                                      unawaited(
                                        navigator.push<void>(
                                          MaterialPageRoute(
                                            builder: (_) => AnalyticsView(
                                              service: analytics,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.insights_outlined),
                                    label: const Text('Mở thống kê sử dụng'),
                                  ),
                                TextButton.icon(
                                  onPressed: checking
                                      ? null
                                      : () => unawaited(
                                          analytics.refreshAccess(
                                            userInitiated: true,
                                          ),
                                        ),
                                  icon: checking
                                      ? const SizedBox.square(
                                          dimension: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.verified_user_outlined,
                                          size: 16,
                                        ),
                                  label: Text(
                                    checking
                                        ? 'Đang kiểm tra…'
                                        : 'Kiểm tra quyền dashboard',
                                  ),
                                ),
                              ],
                            ),
                            if (message.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                message,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: analytics.canView.value
                                          ? null
                                          : Theme.of(context).colorScheme.error,
                                    ),
                              ),
                            ],
                            if (analytics.status.value.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(analytics.status.value),
                            ],
                            if (analytics.dropped.value +
                                    analytics.rejected.value >
                                0) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Sự kiện bỏ qua trên máy: ${analytics.dropped.value}; server từ chối: ${analytics.rejected.value}',
                              ),
                            ],
                          ],
                        );
                      }),
                      const SizedBox(height: 24),
                    ],
                    if (Get.isRegistered<AppLocaleService>()) ...[
                      _SettingsHeading(tr('common.language')),
                      Obx(() {
                        final localeSvc = Get.find<AppLocaleService>();
                        final active = localeSvc.language.value;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final lang in AppLanguage.values)
                              ChoiceChip(
                                key: Key('settings-language-${lang.code}'),
                                label: Text(lang.nativeLabel),
                                selected: active == lang,
                                onSelected: (_) =>
                                    unawaited(localeSvc.setLanguage(lang)),
                              ),
                          ],
                        );
                      }),
                      const SizedBox(height: 20),
                    ],
                    _SettingsHeading(trBi('Giao diện', 'Appearance')),
                    const Text('Theme'),
                    const SizedBox(height: 8),
                    Obx(() {
                      final currentChoice = theme.choice.value;
                      final pro = Get.isRegistered<ProSubscriptionService>()
                          ? Get.find<ProSubscriptionService>()
                          : null;
                      pro?.entitlement.value;
                      pro?.previewTheme.value;
                      return Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final choice in AppThemeChoice.available) ...[
                            () {
                              final unlocked =
                                  pro == null || pro.canUseTheme(choice);
                              return ChoiceChip(
                                key: Key('settings-theme-${choice.name}'),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                avatar: Icon(choice.icon, size: 16),
                                label: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        choice.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (choice.isPro) ...[
                                      const SizedBox(width: 4),
                                      ProBadge(
                                        compact: true,
                                        locked: !unlocked,
                                      ),
                                    ],
                                  ],
                                ),
                                selected: currentChoice == choice,
                                onSelected: (_) {
                                  if (!unlocked) {
                                    unawaited(
                                      showProPaywallDialog(
                                        context,
                                        requestedTheme: choice,
                                      ),
                                    );
                                    return;
                                  }
                                  unawaited(theme.setChoice(choice));
                                },
                              );
                            }(),
                          ],
                        ],
                      );
                    }),
                    const SizedBox(height: 20),
                    Obx(
                      () => _ScaleControl(
                        id: 'font',
                        title: 'Cỡ chữ',
                        description: 'Điều chỉnh chữ trong toàn bộ ứng dụng.',
                        value: settings.fontScale.value,
                        min: AppSettingsService.minFontScale,
                        max: AppSettingsService.maxFontScale,
                        onChanged: settings.setFontScale,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Obx(
                      () => _ScaleControl(
                        id: 'interface',
                        title: 'Kích thước giao diện',
                        description:
                            'Phóng to hoặc thu nhỏ widget, nút, biểu tượng và khoảng cách. Chữ cũng thay đổi theo.',
                        value: settings.interfaceScale.value,
                        min: AppSettingsService.minInterfaceScale,
                        max: AppSettingsService.maxInterfaceScale,
                        onChanged: settings.setInterfaceScale,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Xem trước',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            const Text('App Management Center'),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () {},
                              icon: const Icon(Icons.visibility_outlined),
                              label: const Text('Nút mẫu'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('reset-display-settings'),
                      onPressed: () => unawaited(settings.resetDisplay()),
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Đặt lại kích thước về 100%'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Thay đổi được áp dụng ngay và tự lưu trên thiết bị này.',
                    ),
                    Obx(
                      () => settings.saveError.value.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              settings.saveError.value,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                    ),
                    if (WindowsAutoStartService().isSupported) ...[
                      const SizedBox(height: 24),
                      const _SettingsHeading('Cài đặt chung'),
                      const _AutoStartSetting(),
                    ],
                    if (Get.isRegistered<AppLockService>()) ...[
                      const SizedBox(height: 24),
                      const _SettingsHeading('Khóa ứng dụng'),
                      const _AppLockSettings(),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _ScaleControl extends StatelessWidget {
  const _ScaleControl({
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
      Text(
        '$title · ${(value * 100).round()}%',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 4),
      Text(description, style: Theme.of(context).textTheme.bodySmall),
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

class _AutoStartSetting extends StatefulWidget {
  const _AutoStartSetting();
  @override
  State<_AutoStartSetting> createState() => _AutoStartSettingState();
}

class _AutoStartSettingState extends State<_AutoStartSetting> {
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

class _AppLockSettings extends StatelessWidget {
  const _AppLockSettings();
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
