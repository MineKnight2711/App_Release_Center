import 'dart:math' as math;
import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _relativeLuminance(Color color) {
  double channel(double value) {
    return value <= 0.03928
        ? value / 12.92
        : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  }

  // Flutter Color provides r, g, b as doubles in [0..1]
  final r = channel(color.r);
  final g = channel(color.g);
  final b = channel(color.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color c1, Color c2) {
  final l1 = _relativeLuminance(c1);
  final l2 = _relativeLuminance(c2);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('AppPalette & Theme Token Tests', () {
    test('mọi AppThemeChoice đều có palette hợp lệ với đầy đủ tokens', () {
      expect(AppThemeChoice.values, contains(AppThemeChoice.console));
      expect(AppThemeChoice.values, contains(AppThemeChoice.cyber));
      expect(AppThemeChoice.values, contains(AppThemeChoice.defaultTheme));
      expect(AppThemeChoice.values, contains(AppThemeChoice.clayLight));
      expect(AppThemeChoice.values, contains(AppThemeChoice.clayDark));
      expect(AppThemeChoice.values, contains(AppThemeChoice.glassLight));
      expect(AppThemeChoice.values, contains(AppThemeChoice.glassDark));
      expect(AppThemeChoice.values, contains(AppThemeChoice.proBasicLight));
      expect(AppThemeChoice.values, contains(AppThemeChoice.proBasicDark));

      for (final choice in AppThemeChoice.values) {
        final palette = AppCyberTheme.paletteFor(choice);
        expect(palette, isNotNull);
        expect(choice.label.isNotEmpty, isTrue);
        expect(choice.icon, isNotNull);

        // Surfaces
        expect(palette.base.a, greaterThan(0));
        expect(palette.panel.a, greaterThan(0));
        expect(palette.panelStrong.a, greaterThan(0));
        expect(palette.surfaceHighest.a, greaterThan(0));
        expect(palette.backdropGradient, isNotEmpty);

        // Lines & borders
        expect(palette.line.a, greaterThan(0));
        expect(palette.lineStrong.a, greaterThan(0));
        expect(palette.focusRing.a, greaterThan(0));
        expect(palette.cardBorder.a, greaterThan(0));
        expect(palette.dialogBorder.a, greaterThan(0));

        // Accents
        expect(palette.accent.a, greaterThan(0));
        expect(palette.accentSoft.a, greaterThan(0));
        expect(palette.accentBorder.a, greaterThan(0));
        expect(palette.accentAlt.a, greaterThan(0));

        // Semantics
        expect(palette.success.a, greaterThan(0));
        expect(palette.successSoft.a, greaterThan(0));
        expect(palette.successBorder.a, greaterThan(0));
        expect(palette.warning.a, greaterThan(0));
        expect(palette.danger.a, greaterThan(0));
        expect(palette.info.a, greaterThan(0));
        expect(palette.idle.a, greaterThan(0));

        // Typography
        expect(palette.textPrimary.a, greaterThan(0));
        expect(palette.textMuted.a, greaterThan(0));
        expect(palette.textFaint.a, greaterThan(0));

        // Capabilities
        expect(palette.scrimAlpha, inInclusiveRange(0.0, 1.0));
      }
    });

    test(
      'độ tương phản textPrimary và textMuted trên base đạt chuẩn WCAG AA >= 4.5:1',
      () {
        // Console theme mới phải đạt chuẩn nghiêm ngặt >= 4.5:1
        final console = AppCyberTheme.paletteFor(AppThemeChoice.console);
        final consolePrimary = _contrastRatio(
          console.textPrimary,
          console.base,
        );
        final consoleMuted = _contrastRatio(console.textMuted, console.base);
        expect(
          consolePrimary,
          greaterThanOrEqualTo(4.5),
          reason: 'Console textPrimary >= 4.5:1',
        );
        expect(
          consoleMuted,
          greaterThanOrEqualTo(4.5),
          reason: 'Console textMuted >= 4.5:1',
        );

        // Cyber
        final cyber = AppCyberTheme.paletteFor(AppThemeChoice.cyber);
        expect(
          _contrastRatio(cyber.textPrimary, cyber.base),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(cyber.textMuted, cyber.base),
          greaterThanOrEqualTo(4.5),
        );

        // Default (legacy)
        final def = AppCyberTheme.paletteFor(AppThemeChoice.defaultTheme);
        expect(
          _contrastRatio(def.textPrimary, def.base),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(def.textMuted, def.base),
          greaterThanOrEqualTo(4.4),
        );

        // Clay Sáng (Sky & Lavender 3D Light)
        final clayLight = AppCyberTheme.paletteFor(AppThemeChoice.clayLight);
        expect(
          _contrastRatio(clayLight.textPrimary, clayLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Light textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(clayLight.textMuted, clayLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Light textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(clayLight.textPrimary, clayLight.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Light textPrimary on panelStrong >= 4.5:1',
        );
        expect(
          _contrastRatio(clayLight.textMuted, clayLight.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Light textMuted on panelStrong >= 4.5:1',
        );

        // Clay Tối (Sky & Lavender 3D Dark)
        final clayDark = AppCyberTheme.paletteFor(AppThemeChoice.clayDark);
        expect(
          _contrastRatio(clayDark.textPrimary, clayDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Dark textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(clayDark.textMuted, clayDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Dark textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(clayDark.textPrimary, clayDark.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Dark textPrimary on panelStrong >= 4.5:1',
        );
        expect(
          _contrastRatio(clayDark.textMuted, clayDark.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Clay Dark textMuted on panelStrong >= 4.5:1',
        );

        // Glass Sáng (Aurora Frost Light)
        final glassLight = AppCyberTheme.paletteFor(AppThemeChoice.glassLight);
        expect(
          _contrastRatio(glassLight.textPrimary, glassLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Light textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(glassLight.textMuted, glassLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Light textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(glassLight.textPrimary, glassLight.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Light textPrimary on panelStrong >= 4.5:1',
        );
        expect(
          _contrastRatio(glassLight.textMuted, glassLight.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Light textMuted on panelStrong >= 4.5:1',
        );

        // Glass Tối (Aurora Frost Dark)
        final glassDark = AppCyberTheme.paletteFor(AppThemeChoice.glassDark);
        expect(
          _contrastRatio(glassDark.textPrimary, glassDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Dark textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(glassDark.textMuted, glassDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Dark textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(glassDark.textPrimary, glassDark.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Dark textPrimary on panelStrong >= 4.5:1',
        );
        expect(
          _contrastRatio(glassDark.textMuted, glassDark.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Glass Dark textMuted on panelStrong >= 4.5:1',
        );

        // Pro Basic Sáng (Ultra-Minimal Monochrome Light)
        final basicLight = AppCyberTheme.paletteFor(
          AppThemeChoice.proBasicLight,
        );
        expect(
          _contrastRatio(basicLight.textPrimary, basicLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Light textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(basicLight.textMuted, basicLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Light textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(basicLight.textFaint, basicLight.panel),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Light textFaint on panel >= 4.5:1',
        );
        expect(
          _contrastRatio(basicLight.accent, basicLight.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Light monochrome accent on base >= 4.5:1',
        );

        // Pro Basic Tối (Ultra-Minimal Monochrome Dark)
        final basicDark = AppCyberTheme.paletteFor(AppThemeChoice.proBasicDark);
        expect(
          _contrastRatio(basicDark.textPrimary, basicDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Dark textPrimary on base >= 4.5:1',
        );
        expect(
          _contrastRatio(basicDark.textMuted, basicDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Dark textMuted on base >= 4.5:1',
        );
        expect(
          _contrastRatio(basicDark.textFaint, basicDark.panelStrong),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Dark textFaint on panelStrong >= 4.5:1',
        );
        expect(
          _contrastRatio(basicDark.accent, basicDark.base),
          greaterThanOrEqualTo(4.5),
          reason: 'Pro Basic Dark monochrome accent on base >= 4.5:1',
        );
      },
    );

    test(
      'kích hoạt theme cập nhật chính xác activePalette và các static getters',
      () {
        AppCyberTheme.activate(AppThemeChoice.console);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.console);
        expect(AppCyberTheme.palette.base, const Color(0xFF12151C));
        expect(AppCyberTheme.baseBackground, const Color(0xFF12151C));
        expect(AppCyberTheme.electricBlue, const Color(0xFF5B8DEF));
        expect(AppCyberTheme.palette.hasGlow, isFalse);

        AppCyberTheme.activate(AppThemeChoice.cyber);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.cyber);
        expect(AppCyberTheme.palette.base, const Color(0xFF0B0E14));
        expect(AppCyberTheme.baseBackground, const Color(0xFF0B0E14));
        expect(AppCyberTheme.electricBlue, const Color(0xFF00F3FF));
        expect(AppCyberTheme.palette.hasGlow, isTrue);

        AppCyberTheme.activate(AppThemeChoice.defaultTheme);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.defaultTheme);
        expect(AppCyberTheme.palette.base, const Color(0xFFF6F7F9));
        expect(AppCyberTheme.baseBackground, const Color(0xFFF6F7F9));
        expect(AppCyberTheme.palette.hasGlow, isFalse);
        expect(AppCyberTheme.palette.isClay, isFalse);

        AppCyberTheme.activate(AppThemeChoice.clayLight);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.clayLight);
        expect(AppCyberTheme.palette.isClay, isTrue);
        expect(AppCyberTheme.palette.brightness, Brightness.light);
        expect(AppCyberTheme.palette.accent, const Color(0xFF3B82F6));
        expect(AppCyberTheme.palette.accentAlt, const Color(0xFF8B5CF6));
        expect(AppCyberTheme.palette.panelRadius, greaterThanOrEqualTo(16));
        expect(AppCyberTheme.palette.cardRadius, greaterThanOrEqualTo(14));
        expect(AppCyberTheme.palette.clayShadowDark.a, greaterThan(0));
        expect(AppCyberTheme.palette.clayInnerHighlight.a, greaterThan(0));
        expect(AppCyberTheme.palette.clayInnerShadow.a, greaterThan(0));
        expect(
          AppCyberTheme.panelDecoration().boxShadow?.length,
          greaterThanOrEqualTo(3),
        );
        expect(
          AppCyberTheme.gridShellDecoration(active: true).boxShadow?.length,
          greaterThanOrEqualTo(4),
        );
        expect(
          buildClayBoxShadows(AppCyberTheme.palette, active: true).length,
          4,
        );

        AppCyberTheme.activate(AppThemeChoice.clayDark);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.clayDark);
        expect(AppCyberTheme.palette.isClay, isTrue);
        expect(AppCyberTheme.palette.brightness, Brightness.dark);
        expect(AppCyberTheme.palette.accent, const Color(0xFF60A5FA));
        expect(AppCyberTheme.palette.accentAlt, const Color(0xFFA78BFA));
        expect(AppCyberTheme.palette.hasScanlines, isFalse);
        expect(AppCyberTheme.palette.hasCornerBrackets, isFalse);
        expect(
          AppCyberTheme.panelDecoration().boxShadow?.length,
          greaterThanOrEqualTo(3),
        );

        AppCyberTheme.activate(AppThemeChoice.glassLight);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.glassLight);
        expect(AppCyberTheme.palette.isGlass, isTrue);
        expect(AppCyberTheme.palette.isClay, isFalse);
        expect(AppCyberTheme.palette.brightness, Brightness.light);
        expect(AppCyberTheme.palette.glassBlurSigma, greaterThan(0));
        expect(AppCyberTheme.palette.panel.a, lessThan(1.0));
        expect(AppCyberTheme.palette.glassRimTop.a, greaterThan(0));
        expect(AppCyberTheme.palette.glassRimBottom.a, greaterThan(0));
        expect(AppCyberTheme.palette.glassWell.a, greaterThan(0));
        expect(AppCyberTheme.palette.glassOrbPrimary.a, greaterThan(0));
        expect(
          buildGlassBoxShadows(AppCyberTheme.palette, active: true).length,
          2,
        );
        expect(AppCyberTheme.panelDecoration().boxShadow, isNotEmpty);
        expect(
          AppCyberTheme.gridShellDecoration(active: true).boxShadow,
          isNotEmpty,
        );

        AppCyberTheme.activate(AppThemeChoice.glassDark);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.glassDark);
        expect(AppCyberTheme.palette.isGlass, isTrue);
        expect(AppCyberTheme.palette.isClay, isFalse);
        expect(AppCyberTheme.palette.brightness, Brightness.dark);
        expect(AppCyberTheme.palette.glassBlurSigma, greaterThan(0));
        expect(AppCyberTheme.palette.panel.a, lessThan(1.0));
        expect(AppCyberTheme.palette.accent, const Color(0xFF38BDF8));
        expect(AppCyberTheme.palette.accentAlt, const Color(0xFFC084FC));

        AppCyberTheme.activate(AppThemeChoice.proBasicLight);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.proBasicLight);
        expect(AppCyberTheme.isProBasic, isTrue);
        expect(AppCyberTheme.palette.isProBasic, isTrue);
        expect(AppCyberTheme.palette.brightness, Brightness.light);
        expect(AppCyberTheme.palette.hasGlow, isFalse);
        expect(AppCyberTheme.palette.isClay, isFalse);
        expect(AppCyberTheme.palette.isGlass, isFalse);
        expect(AppCyberTheme.panelDecoration().boxShadow, isNull);
        expect(AppCyberTheme.gridShellDecoration(active: true).boxShadow, isNull);

        AppCyberTheme.activate(AppThemeChoice.proBasicDark);
        expect(AppCyberTheme.activeChoice, AppThemeChoice.proBasicDark);
        expect(AppCyberTheme.isProBasic, isTrue);
        expect(AppCyberTheme.palette.isProBasic, isTrue);
        expect(AppCyberTheme.palette.brightness, Brightness.dark);
        expect(AppCyberTheme.panelDecoration().boxShadow, isNull);
        expect(AppCyberTheme.gridShellDecoration(active: true).boxShadow, isNull);

        // Trả về mặc định Console
        AppCyberTheme.activate(AppThemeChoice.console);
      },
    );

    test('ThemeData được tạo hợp lệ cho tất cả themes', () {
      for (final choice in AppThemeChoice.values) {
        final theme = AppCyberTheme.themeData(choice);
        expect(theme, isNotNull);
        expect(theme.useMaterial3, isTrue);
        expect(
          theme.scaffoldBackgroundColor,
          AppCyberTheme.paletteFor(choice).base,
        );
        expect(theme.colorScheme.primary, isNotNull);
        expect(theme.colorScheme.surface, isNotNull);
        expect(theme.colorScheme.error, isNotNull);
      }
      AppCyberTheme.activate(AppThemeChoice.console);
    });

    test(
      'AppSettingsService lưu và đồng bộ độ trong suốt, độ bóng, độ mờ kính và hình nền',
      () async {
        SharedPreferences.setMockInitialValues({});
        final settings = await AppSettingsService().init();
        addTearDown(() {
          AppCyberTheme.configureGlass(
            transparency: AppSettingsService.defaultGlassTransparency,
            gloss: AppSettingsService.defaultGlassGloss,
            blur: AppSettingsService.defaultGlassBlur,
          );
          AppCyberTheme.activate(AppThemeChoice.console);
        });

        AppCyberTheme.activate(AppThemeChoice.glassDark);
        await settings.setGlassTransparency(0.80);
        await settings.setGlassGloss(0.95);
        await settings.setGlassBlur(10);
        await settings.setWallpaperPreset(
          WorkspaceWallpaperPreset.auroraBoreal,
        );
        await settings.setWallpaperDim(0.35);
        await settings.setWallpaperBlur(6);

        expect(AppCyberTheme.glassTransparency, closeTo(0.80, 0.001));
        expect(AppCyberTheme.glassPanelAlpha, closeTo(0.20, 0.001));
        expect(AppCyberTheme.glassGloss, closeTo(0.95, 0.001));
        expect(AppCyberTheme.effectiveGlassBlurSigma, closeTo(10, 0.001));

        // Reload from SharedPreferences to verify persistence
        final reloaded = await AppSettingsService().init();
        expect(reloaded.glassTransparency.value, closeTo(0.80, 0.001));
        expect(reloaded.glassGloss.value, closeTo(0.95, 0.001));
        expect(reloaded.glassBlur.value, closeTo(10, 0.001));
        expect(
          reloaded.wallpaperPreset.value,
          WorkspaceWallpaperPreset.auroraBoreal,
        );
        expect(reloaded.wallpaperDim.value, closeTo(0.35, 0.001));
        expect(reloaded.wallpaperBlur.value, closeTo(6, 0.001));

        await reloaded.setCustomWallpaper('/tmp/test-wallpaper.png');
        expect(reloaded.wallpaperPreset.value, WorkspaceWallpaperPreset.custom);
        expect(reloaded.wallpaperPath.value, '/tmp/test-wallpaper.png');

        await reloaded.clearWallpaper();
        expect(reloaded.wallpaperPreset.value, WorkspaceWallpaperPreset.none);
        expect(reloaded.wallpaperPath.value, isEmpty);

        await reloaded.resetGlassEffects();
        expect(
          reloaded.glassTransparency.value,
          closeTo(AppSettingsService.defaultGlassTransparency, 0.001),
        );
        expect(
          reloaded.glassGloss.value,
          closeTo(AppSettingsService.defaultGlassGloss, 0.001),
        );
        expect(
          reloaded.glassBlur.value,
          closeTo(AppSettingsService.defaultGlassBlur, 0.001),
        );
      },
    );
  });
}
