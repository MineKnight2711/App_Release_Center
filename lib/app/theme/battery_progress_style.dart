import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

enum BatteryProgressStyle {
  auto(Icons.auto_awesome_outlined),
  liquidWave(Icons.water_rounded),
  electricCharge(Icons.bolt_rounded),
  claySculpted(Icons.layers_outlined),
  quantumPulse(Icons.monitor_heart_outlined),
  hyperCharge(Icons.flash_on_rounded),
  minimalSilk(Icons.waves_outlined),
  classic(Icons.battery_std_rounded);

  const BatteryProgressStyle(this.icon);

  final IconData icon;

  String get label => tr('battery.style.$name');
  String get description => tr('battery.style.$name.desc');

  static BatteryProgressStyle fromPreference(Object? value) {
    for (final style in values) {
      if (style.name == value) return style;
    }
    return auto;
  }
}

BatteryProgressStyle resolveEffectiveBatteryStyle({
  required BatteryProgressStyle preference,
  required AppThemeChoice theme,
  required bool hasProVisualAccess,
}) {
  if (!hasProVisualAccess) return BatteryProgressStyle.classic;
  if (preference != BatteryProgressStyle.auto) return preference;
  return switch (theme) {
    AppThemeChoice.glassLight ||
    AppThemeChoice.glassDark => BatteryProgressStyle.liquidWave,
    AppThemeChoice.clayLight ||
    AppThemeChoice.clayDark => BatteryProgressStyle.claySculpted,
    AppThemeChoice.cyber => BatteryProgressStyle.electricCharge,
    AppThemeChoice.console => BatteryProgressStyle.quantumPulse,
    AppThemeChoice.defaultTheme ||
    AppThemeChoice.proBasicLight ||
    AppThemeChoice.proBasicDark => BatteryProgressStyle.minimalSilk,
  };
}

enum BatteryProgressStatus {
  running(Icons.bolt_rounded),
  completed(Icons.check_rounded),
  failed(Icons.error_outline_rounded),
  idle(Icons.battery_0_bar_rounded);

  const BatteryProgressStatus(this.icon);

  final IconData icon;

  String get label => tr('battery.status.$name');

  Color accent(AppPalette palette) => switch (this) {
    running => palette.accent,
    completed => palette.success,
    failed => palette.danger,
    idle => palette.textMuted,
  };
}
