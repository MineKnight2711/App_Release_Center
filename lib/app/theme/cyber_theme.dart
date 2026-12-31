import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/mac_store_repository_access.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/clay_painter.dart';
import 'package:app_management_center/app/theme/glass_painter.dart';
import 'package:app_management_center/app/theme/palettes/clay_dark.dart';
import 'package:app_management_center/app/theme/palettes/clay_light.dart';
import 'package:app_management_center/app/theme/palettes/console.dart';
import 'package:app_management_center/app/theme/palettes/cyber.dart';
import 'package:app_management_center/app/theme/palettes/default.dart';
import 'package:app_management_center/app/theme/palettes/glass_dark.dart';
import 'package:app_management_center/app/theme/palettes/glass_light.dart';
import 'package:app_management_center/app/theme/palettes/pro_basic_dark.dart';
import 'package:app_management_center/app/theme/palettes/pro_basic_light.dart';
import 'package:flutter/material.dart';

enum AppThemeChoice {
  console,
  cyber,
  defaultTheme,
  clayLight,
  clayDark,
  glassLight,
  glassDark,
  proBasicLight,
  proBasicDark;

  static Iterable<AppThemeChoice> get available =>
      isMacStoreBuild ? values.where((theme) => !theme.isPro) : values;
}

extension AppThemeChoiceLabel on AppThemeChoice {
  String get label {
    return switch (this) {
      AppThemeChoice.console => tr('theme.console'),
      AppThemeChoice.cyber => tr('theme.cyber'),
      AppThemeChoice.defaultTheme => tr('theme.default'),
      AppThemeChoice.clayLight => tr('theme.clay_light'),
      AppThemeChoice.clayDark => tr('theme.clay_dark'),
      AppThemeChoice.glassLight => tr('theme.glass_light'),
      AppThemeChoice.glassDark => tr('theme.glass_dark'),
      AppThemeChoice.proBasicLight => tr('theme.pro_basic_light'),
      AppThemeChoice.proBasicDark => tr('theme.pro_basic_dark'),
    };
  }

  IconData get icon {
    return switch (this) {
      AppThemeChoice.console => Icons.space_dashboard_outlined,
      AppThemeChoice.cyber => Icons.bolt_outlined,
      AppThemeChoice.defaultTheme => Icons.light_mode_outlined,
      AppThemeChoice.clayLight => Icons.wb_cloudy_outlined,
      AppThemeChoice.clayDark => Icons.nights_stay_outlined,
      AppThemeChoice.glassLight => Icons.auto_awesome_outlined,
      AppThemeChoice.glassDark => Icons.blur_on_rounded,
      AppThemeChoice.proBasicLight => Icons.crop_square_rounded,
      AppThemeChoice.proBasicDark => Icons.contrast_rounded,
    };
  }

  /// Claymorphism 3D, Glassmorphism, and Pro Basic (Ultra-Minimal) require AMC Pro.
  bool get isPro => switch (this) {
    AppThemeChoice.clayLight ||
    AppThemeChoice.clayDark ||
    AppThemeChoice.glassLight ||
    AppThemeChoice.glassDark ||
    AppThemeChoice.proBasicLight ||
    AppThemeChoice.proBasicDark => true,
    AppThemeChoice.console ||
    AppThemeChoice.cyber ||
    AppThemeChoice.defaultTheme => false,
  };
}

class AppCyberTheme {
  const AppCyberTheme._();

  static AppThemeChoice _activeChoice = AppThemeChoice.console;
  static AppPalette _activePalette = consolePalette;

  // Live user-tunable Glassmorphism parameters synced from AppSettingsService.
  static double _glassTransparency = 0.62;
  static double _glassGloss = 0.65;
  static double _glassBlur = 16.0;

  static AppPalette get palette => _activePalette;
  static AppPalette get activePalette => _activePalette;
  static AppThemeChoice get activeChoice => _activeChoice;
  static bool get isProBasic => _activePalette.isProBasic;

  static double get glassTransparency => _glassTransparency;
  static double get glassGloss => _glassGloss;
  static double get glassBlur => _glassBlur;

  /// Effective opacity (0.10..0.88) of outer frosted glass panels based on user
  /// transparency preference (higher transparency = clearer see-through glass).
  static double get glassPanelAlpha =>
      (1.0 - _glassTransparency).clamp(0.10, 0.88);

  /// Effective opacity of inner frosted glass cards — slightly crisper than
  /// their parent panel so card boundaries stay readable over bright wallpapers.
  static double get glassCardAlpha =>
      (glassPanelAlpha + 0.10).clamp(0.14, 0.92);

  /// Effective opacity of recessed glass trenches (LOG box, search, inputs).
  static double get glassWellAlpha =>
      (glassPanelAlpha + 0.18).clamp(0.24, 0.90);

  /// Effective `BackdropFilter` blur sigma when Glassmorphism is active.
  static double get effectiveGlassBlurSigma =>
      _activePalette.isGlass ? _glassBlur : 0.0;

  static Color glassPanelFill([AppPalette? target]) {
    final p = target ?? _activePalette;
    return p.panel.withValues(alpha: glassPanelAlpha);
  }

  static Color glassCardFill([AppPalette? target]) {
    final p = target ?? _activePalette;
    return p.panelStrong.withValues(alpha: glassCardAlpha);
  }

  static Color glassWellFill([AppPalette? target]) {
    final p = target ?? _activePalette;
    return p.glassWell.withValues(alpha: glassWellAlpha);
  }

  static void configureGlass({
    double? transparency,
    double? gloss,
    double? blur,
  }) {
    if (transparency != null && transparency.isFinite) {
      _glassTransparency = transparency.clamp(0.10, 0.88);
    }
    if (gloss != null && gloss.isFinite) {
      _glassGloss = gloss.clamp(0.0, 1.0);
    }
    if (blur != null && blur.isFinite) {
      _glassBlur = blur.clamp(0.0, 32.0);
    }
  }

  @Deprecated('Gỡ bỏ công tắc nhị phân. Dùng AppCyberTheme.palette.* hoặc AppCyberTheme.activePalette.*')
  static bool get isCyber => _activeChoice == AppThemeChoice.cyber;

  static Color get baseBackground => _activePalette.base;
  static Color get panelBackground => _activePalette.panel;
  static Color get panelBackgroundStrong => _activePalette.panelStrong;
  static Color get electricBlue => _activePalette.accent;
  static Color get neonGreen => _activePalette.accentAlt;
  static Color get lineBlue => _activePalette.line;
  static Color get textPrimary => _activePalette.textPrimary;
  static Color get textMuted => _activePalette.textMuted;
  static Color get textFaint => _activePalette.textFaint;

  // Semantic getters
  static Color get success => _activePalette.success;
  static Color get warning => _activePalette.warning;
  static Color get danger => _activePalette.danger;
  static Color get info => _activePalette.info;
  static Color get idle => _activePalette.idle;

  /// Carries a caution that is not a failure, so it must not read as an error.
  static Color get amber => _activePalette.warning;

  static List<Color> get backdropGradientColors => _activePalette.backdropGradient;

  static void activate(AppThemeChoice choice) {
    _activeChoice = choice;
    _activePalette = paletteFor(choice);
  }

  static AppPalette paletteFor(AppThemeChoice choice) {
    return switch (choice) {
      AppThemeChoice.console => consolePalette,
      AppThemeChoice.cyber => cyberPalette,
      AppThemeChoice.defaultTheme => defaultPalette,
      AppThemeChoice.clayLight => clayLightPalette,
      AppThemeChoice.clayDark => clayDarkPalette,
      AppThemeChoice.glassLight => glassLightPalette,
      AppThemeChoice.glassDark => glassDarkPalette,
      AppThemeChoice.proBasicLight => proBasicLightPalette,
      AppThemeChoice.proBasicDark => proBasicDarkPalette,
    };
  }

  static ThemeData themeData([AppThemeChoice choice = AppThemeChoice.console]) {
    activate(choice);
    final palette = _activePalette;
    final scheme = switch (choice) {
      AppThemeChoice.console => ColorScheme.dark(
        brightness: Brightness.dark,
        primary: palette.accent,
        onPrimary: const Color(0xFF0C1017),
        secondary: palette.accentAlt,
        onSecondary: const Color(0xFF04140D),
        surface: palette.panel,
        onSurface: palette.textPrimary,
        onSurfaceVariant: palette.textMuted,
        error: palette.danger,
        onError: Colors.white,
        outline: palette.line,
        outlineVariant: palette.lineStrong,
        tertiary: palette.info,
        onTertiary: const Color(0xFF001433),
        surfaceContainerHighest: palette.surfaceHighest,
        secondaryContainer: const Color(0xFF1B332A),
        onSecondaryContainer: palette.textPrimary,
        tertiaryContainer: const Color(0xFF1E2D44),
        onTertiaryContainer: palette.textPrimary,
      ),
      AppThemeChoice.cyber => ColorScheme.dark(
        brightness: Brightness.dark,
        primary: cyberPalette.accent,
        onPrimary: const Color(0xFF00141A),
        secondary: cyberPalette.accentAlt,
        onSecondary: const Color(0xFF061700),
        surface: cyberPalette.panel,
        onSurface: cyberPalette.textPrimary,
        onSurfaceVariant: cyberPalette.textMuted,
        error: const Color(0xFFFF6B87),
        onError: Colors.black,
        outline: cyberPalette.line,
        outlineVariant: const Color(0x5C6E8CA8),
        tertiary: const Color(0xFF4D7DFF),
        onTertiary: const Color(0xFF000F2B),
        surfaceContainerHighest: cyberPalette.surfaceHighest,
        secondaryContainer: const Color(0xB0193D26),
        onSecondaryContainer: cyberPalette.textPrimary,
        tertiaryContainer: const Color(0xA61D314B),
        onTertiaryContainer: cyberPalette.textPrimary,
      ),
      AppThemeChoice.defaultTheme => ColorScheme.light(
        brightness: Brightness.light,
        primary: defaultPalette.accent,
        onPrimary: Colors.white,
        secondary: const Color(0xFF667085),
        onSecondary: Colors.white,
        surface: defaultPalette.panelStrong,
        onSurface: defaultPalette.textPrimary,
        onSurfaceVariant: defaultPalette.textMuted,
        error: const Color(0xFFB42342),
        onError: Colors.white,
        outline: defaultPalette.line,
        outlineVariant: defaultPalette.line,
        tertiary: const Color(0xFF667085),
        onTertiary: Colors.white,
        surfaceContainerHighest: defaultPalette.surfaceHighest,
        secondaryContainer: const Color(0xFFE9EDF2),
        onSecondaryContainer: defaultPalette.textPrimary,
        tertiaryContainer: const Color(0xFFE9EDF2),
        onTertiaryContainer: defaultPalette.textPrimary,
      ),
      AppThemeChoice.clayLight => ColorScheme.light(
        brightness: Brightness.light,
        primary: clayLightPalette.accent,
        onPrimary: Colors.white,
        secondary: clayLightPalette.accentAlt,
        onSecondary: Colors.white,
        surface: clayLightPalette.panelStrong,
        onSurface: clayLightPalette.textPrimary,
        onSurfaceVariant: clayLightPalette.textMuted,
        error: clayLightPalette.danger,
        onError: Colors.white,
        outline: clayLightPalette.line,
        outlineVariant: clayLightPalette.lineStrong,
        tertiary: clayLightPalette.info,
        onTertiary: Colors.white,
        surfaceContainerHighest: clayLightPalette.surfaceHighest,
        secondaryContainer: const Color(0xFFDCE8FE),
        onSecondaryContainer: clayLightPalette.textPrimary,
        tertiaryContainer: const Color(0xFFEDE7FE),
        onTertiaryContainer: clayLightPalette.textPrimary,
      ),
      AppThemeChoice.clayDark => ColorScheme.dark(
        brightness: Brightness.dark,
        primary: clayDarkPalette.accent,
        onPrimary: const Color(0xFF0A1426),
        secondary: clayDarkPalette.accentAlt,
        onSecondary: const Color(0xFF150D2E),
        surface: clayDarkPalette.panelStrong,
        onSurface: clayDarkPalette.textPrimary,
        onSurfaceVariant: clayDarkPalette.textMuted,
        error: clayDarkPalette.danger,
        onError: const Color(0xFF2B0712),
        outline: clayDarkPalette.line,
        outlineVariant: clayDarkPalette.lineStrong,
        tertiary: clayDarkPalette.info,
        onTertiary: const Color(0xFF150D2E),
        surfaceContainerHighest: clayDarkPalette.surfaceHighest,
        secondaryContainer: const Color(0xFF2A3B63),
        onSecondaryContainer: clayDarkPalette.textPrimary,
        tertiaryContainer: const Color(0xFF342E5C),
        onTertiaryContainer: clayDarkPalette.textPrimary,
      ),
      AppThemeChoice.glassLight => ColorScheme.light(
        brightness: Brightness.light,
        primary: glassLightPalette.accent,
        onPrimary: Colors.white,
        secondary: glassLightPalette.accentAlt,
        onSecondary: Colors.white,
        surface: glassLightPalette.panelStrong,
        onSurface: glassLightPalette.textPrimary,
        onSurfaceVariant: glassLightPalette.textMuted,
        error: glassLightPalette.danger,
        onError: Colors.white,
        outline: glassLightPalette.line,
        outlineVariant: glassLightPalette.lineStrong,
        tertiary: glassLightPalette.info,
        onTertiary: Colors.white,
        surfaceContainerHighest: glassLightPalette.surfaceHighest,
        secondaryContainer: const Color(0xFFD6EEFC),
        onSecondaryContainer: glassLightPalette.textPrimary,
        tertiaryContainer: const Color(0xFFEAE5FE),
        onTertiaryContainer: glassLightPalette.textPrimary,
      ),
      AppThemeChoice.glassDark => ColorScheme.dark(
        brightness: Brightness.dark,
        primary: glassDarkPalette.accent,
        onPrimary: const Color(0xFF041724),
        secondary: glassDarkPalette.accentAlt,
        onSecondary: const Color(0xFF1A0A2E),
        surface: glassDarkPalette.panelStrong,
        onSurface: glassDarkPalette.textPrimary,
        onSurfaceVariant: glassDarkPalette.textMuted,
        error: glassDarkPalette.danger,
        onError: const Color(0xFF2B0712),
        outline: glassDarkPalette.line,
        outlineVariant: glassDarkPalette.lineStrong,
        tertiary: glassDarkPalette.info,
        onTertiary: const Color(0xFF101336),
        surfaceContainerHighest: glassDarkPalette.surfaceHighest,
        secondaryContainer: const Color(0xB8173A5C),
        onSecondaryContainer: glassDarkPalette.textPrimary,
        tertiaryContainer: const Color(0xB82B2358),
        onTertiaryContainer: glassDarkPalette.textPrimary,
      ),
      AppThemeChoice.proBasicLight => ColorScheme.light(
        brightness: Brightness.light,
        primary: proBasicLightPalette.accent,
        onPrimary: Colors.white,
        secondary: proBasicLightPalette.accentAlt,
        onSecondary: Colors.white,
        surface: proBasicLightPalette.panelStrong,
        onSurface: proBasicLightPalette.textPrimary,
        onSurfaceVariant: proBasicLightPalette.textMuted,
        error: proBasicLightPalette.danger,
        onError: Colors.white,
        outline: proBasicLightPalette.line,
        outlineVariant: proBasicLightPalette.lineStrong,
        tertiary: proBasicLightPalette.info,
        onTertiary: Colors.white,
        surfaceContainerHighest: proBasicLightPalette.surfaceHighest,
        secondaryContainer: proBasicLightPalette.surfaceHighest,
        onSecondaryContainer: proBasicLightPalette.textPrimary,
        tertiaryContainer: proBasicLightPalette.surfaceHighest,
        onTertiaryContainer: proBasicLightPalette.textPrimary,
      ),
      AppThemeChoice.proBasicDark => ColorScheme.dark(
        brightness: Brightness.dark,
        primary: proBasicDarkPalette.accent,
        onPrimary: const Color(0xFF09090B),
        secondary: proBasicDarkPalette.accentAlt,
        onSecondary: const Color(0xFF09090B),
        surface: proBasicDarkPalette.panelStrong,
        onSurface: proBasicDarkPalette.textPrimary,
        onSurfaceVariant: proBasicDarkPalette.textMuted,
        error: proBasicDarkPalette.danger,
        onError: const Color(0xFF09090B),
        outline: proBasicDarkPalette.line,
        outlineVariant: proBasicDarkPalette.lineStrong,
        tertiary: proBasicDarkPalette.info,
        onTertiary: const Color(0xFF09090B),
        surfaceContainerHighest: proBasicDarkPalette.surfaceHighest,
        secondaryContainer: proBasicDarkPalette.surfaceHighest,
        onSecondaryContainer: proBasicDarkPalette.textPrimary,
        tertiaryContainer: proBasicDarkPalette.surfaceHighest,
        onTertiaryContainer: proBasicDarkPalette.textPrimary,
      ),
    };

    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.base,
      fontFamily: 'Segoe UI Variable',
    );

    final textTheme = base.textTheme.copyWith(
      headlineSmall: _uiText(scheme, size: 22, weight: FontWeight.w700),
      titleLarge: _uiText(scheme, size: 17, weight: FontWeight.w700),
      titleMedium: _uiText(scheme, size: 15, weight: FontWeight.w600),
      titleSmall: _uiText(scheme, size: 13, weight: FontWeight.w700),
      bodyLarge: _uiText(scheme, size: 14),
      bodyMedium: _uiText(scheme, size: 13),
      bodySmall: _uiText(scheme, size: 12, color: palette.textMuted),
      labelLarge: _uiText(scheme, size: 13, weight: FontWeight.w600),
      labelMedium: _uiText(scheme, size: 12, weight: FontWeight.w600),
      labelSmall: _monoText(size: 11, color: palette.textMuted),
    );

    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: palette.hasGlow
            ? palette.base.withValues(alpha: 0.7)
            : ((palette.isClay || palette.isGlass)
                ? palette.panel
                : (palette.isDark ? palette.panel : Colors.white)),
        foregroundColor: palette.textPrimary,
        elevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: _uiText(scheme, size: 15, weight: FontWeight.w700),
      ),
      dividerTheme: DividerThemeData(
        color: palette.hasGlow
            ? palette.accent.withValues(alpha: 0.18)
            : palette.line,
        thickness: 1,
      ),
      cardTheme: CardThemeData(
        elevation: palette.isClay ? 3 : 0,
        shadowColor: palette.isClay ? palette.clayShadowDark : Colors.transparent,
        margin: EdgeInsets.zero,
        color: palette.panelStrong,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.cardRadius),
          side: palette.isClay
              ? BorderSide(color: palette.cardBorder, width: 1)
              : (palette.isGlass
                  ? BorderSide(color: palette.glassRimTop, width: 1)
                  : (palette.isProBasic
                      ? BorderSide(color: palette.line, width: 1)
                      : BorderSide.none)),
        ),
      ),
      dialogTheme: palette.isClay
          ? DialogThemeData(
              backgroundColor: palette.panelStrong,
              surfaceTintColor: Colors.transparent,
              elevation: 12,
              shadowColor: palette.clayShadowDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: palette.dialogBorder, width: 1),
              ),
            )
          : (palette.isGlass
              ? DialogThemeData(
                  backgroundColor: palette.isDark
                      ? const Color(0xE0131C32)
                      : const Color(0xEBFAFDFF),
                  surfaceTintColor: Colors.transparent,
                  elevation: 14,
                  shadowColor: palette.dialogGlowColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: palette.glassRimTop, width: 1.1),
                  ),
                )
              : (palette.isProBasic
                  ? DialogThemeData(
                      backgroundColor: palette.panelStrong,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: palette.dialogBorder, width: 1),
                      ),
                    )
                  : null)),
      popupMenuTheme: palette.isClay
          ? PopupMenuThemeData(
              color: palette.panelStrong,
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              shadowColor: palette.clayShadowDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: palette.cardBorder, width: 1),
              ),
            )
          : (palette.isGlass
              ? PopupMenuThemeData(
                  color: palette.isDark
                      ? const Color(0xE816213B)
                      : const Color(0xF2FFFFFF),
                  surfaceTintColor: Colors.transparent,
                  elevation: 10,
                  shadowColor: palette.dialogGlowColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: palette.glassRimTop, width: 1),
                  ),
                )
              : (palette.isProBasic
                  ? PopupMenuThemeData(
                      color: palette.panelStrong,
                      surfaceTintColor: Colors.transparent,
                      elevation: 2,
                      shadowColor: palette.dialogGlowColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(color: palette.lineStrong, width: 1),
                      ),
                    )
                  : null)),
      iconTheme: IconThemeData(
        color: palette.hasGlow ? palette.accent : palette.textMuted,
        size: 18,
      ),
      tabBarTheme: TabBarThemeData(
        labelStyle: _uiText(scheme, size: 12.2, weight: FontWeight.w700),
        unselectedLabelStyle: _uiText(
          scheme,
          size: 12.2,
          weight: FontWeight.w600,
          color: palette.textMuted,
        ),
        labelColor: (palette.isClay || palette.isGlass)
            ? palette.accent
            : (palette.isDark ? palette.accent : palette.textPrimary),
        unselectedLabelColor: palette.textMuted,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: palette.isClay
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(palette.controlRadius),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [palette.claySurfaceTop, palette.claySurfaceBottom],
                ),
                boxShadow: buildClayBoxShadows(
                  palette,
                  active: true,
                  compact: true,
                ),
              )
            : (palette.isGlass
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(palette.controlRadius),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [palette.panelStrong, palette.panel],
                    ),
                    border: Border.all(color: palette.glassRimTop, width: 1),
                    boxShadow: buildGlassBoxShadows(
                      palette,
                      active: true,
                      compact: true,
                    ),
                  )
                : (palette.isProBasic
                    ? UnderlineTabIndicator(
                        borderSide: BorderSide(
                          color: palette.accent,
                          width: 2,
                        ),
                      )
                    : BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        color: palette.isDark
                            ? palette.accent.withValues(alpha: 0.15)
                            : const Color(0xFFEEF2F6),
                        border: Border.all(
                          color: palette.isDark
                              ? palette.accent.withValues(alpha: 0.48)
                              : palette.lineStrong,
                        ),
                        boxShadow: palette.hasGlow
                            ? [
                                BoxShadow(
                                  color: palette.accent.withValues(alpha: 0.2),
                                  blurRadius: 14,
                                  spreadRadius: -3,
                                ),
                              ]
                            : const [],
                      ))),
        dividerColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        labelStyle: _uiText(scheme, size: 12, color: palette.textMuted),
        filled: true,
        fillColor: palette.isClay
            ? palette.clayWell
            : (palette.isGlass
                ? palette.glassWell
                : (palette.hasGlow
                    ? palette.panelStrong.withValues(alpha: 0.66)
                    : (palette.isDark
                        ? palette.panelStrong
                        : const Color(0xFFFAFBFC)))),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        prefixIconColor: palette.textMuted,
        border: _inputBorder(
          palette.isClay
              ? palette.line.withValues(alpha: palette.isDark ? 0.65 : 0.7)
              : (palette.isGlass
                  ? palette.glassRimTop.withValues(
                      alpha: palette.isDark ? 0.22 : 0.72,
                    )
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.18)
                      : palette.line)),
          radius: palette.controlRadius,
        ),
        enabledBorder: _inputBorder(
          palette.isClay
              ? palette.line.withValues(alpha: palette.isDark ? 0.65 : 0.7)
              : (palette.isGlass
                  ? palette.glassRimTop.withValues(
                      alpha: palette.isDark ? 0.22 : 0.72,
                    )
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.22)
                      : palette.line)),
          radius: palette.controlRadius,
        ),
        focusedBorder: _inputBorder(
          palette.hasGlow
              ? palette.accent.withValues(alpha: 0.88)
              : ((palette.isClay || palette.isGlass)
                  ? palette.accent.withValues(alpha: 0.85)
                  : (palette.isDark
                      ? palette.accent
                      : palette.accent.withValues(alpha: 0.45))),
          radius: palette.controlRadius,
          width: (palette.isClay || palette.isGlass) ? 1.4 : 1,
        ),
        disabledBorder: _inputBorder(
          (palette.isClay || palette.isGlass)
              ? palette.line.withValues(alpha: 0.35)
              : (palette.hasGlow
                  ? palette.accent.withValues(alpha: 0.1)
                  : palette.line.withValues(alpha: 0.7)),
          radius: palette.controlRadius,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            (palette.isClay || palette.isGlass) ? 5 : 2,
          ),
        ),
        side: BorderSide(
          color: palette.hasGlow
              ? palette.accent.withValues(alpha: 0.6)
              : palette.textMuted,
          width: (palette.isClay || palette.isGlass) ? 1.3 : 1.1,
        ),
      ),
      chipTheme: palette.isClay
          ? base.chipTheme.copyWith(
              backgroundColor: palette.panelStrong,
              selectedColor: palette.accentSoft,
              side: BorderSide.none,
              elevation: 3,
              shadowColor: palette.clayShadowDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(palette.controlRadius),
              ),
            )
          : (palette.isGlass
              ? base.chipTheme.copyWith(
                  backgroundColor: palette.panelStrong,
                  selectedColor: palette.accentSoft,
                  side: BorderSide(color: palette.glassRimTop, width: 1),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(palette.controlRadius),
                  ),
                )
              : null),
      listTileTheme: ListTileThemeData(
        iconColor: palette.hasGlow ? palette.accent : palette.textMuted,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _baseButtonStyle(
          background: palette.isProBasic
              ? palette.accent
              : (palette.isClay
                  ? (palette.isDark ? const Color(0xFF3B82F6) : palette.accent)
                  : (palette.isGlass
                      ? const Color(0xFF0EA5E9)
                      : (palette.isDark
                          ? palette.accent.withValues(
                              alpha: palette.hasGlow ? 0.88 : 0.95,
                            )
                          : palette.textPrimary))),
          foreground: palette.isProBasic
              ? (palette.isDark ? const Color(0xFF09090B) : Colors.white)
              : ((palette.isClay || palette.isGlass)
                  ? Colors.white
                  : (palette.isDark ? const Color(0xFF021318) : Colors.white)),
          borderColor: palette.isProBasic
              ? palette.accent
              : (palette.isClay
                  ? Colors.transparent
                  : (palette.isGlass
                      ? Colors.white.withValues(alpha: 0.35)
                      : (palette.isDark
                          ? palette.accent.withValues(
                              alpha: palette.hasGlow ? 0.88 : 0.95,
                            )
                          : palette.textPrimary))),
          glowColor: palette.isProBasic
              ? Colors.transparent
              : (palette.isClay
                  ? palette.accent.withValues(
                      alpha: palette.isDark ? 0.38 : 0.32,
                    )
                  : (palette.isGlass
                      ? palette.accent.withValues(alpha: 0.42)
                      : (palette.hasGlow
                          ? palette.accent.withValues(alpha: 0.36)
                          : Colors.transparent))),
          palette: palette,
          minSize: palette.isProBasic
              ? const Size(0, 34)
              : const Size(0, 38),
          padding: palette.isProBasic
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          clayElevation: 2.5,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _baseButtonStyle(
          background: palette.isProBasic
              ? Colors.transparent
              : ((palette.isClay || palette.isGlass)
                  ? palette.panelStrong
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.06)
                      : (palette.isDark ? palette.panelStrong : Colors.white))),
          foreground: palette.textPrimary,
          borderColor: palette.isProBasic
              ? palette.line
              : (palette.isClay
                  ? palette.line.withValues(
                      alpha: palette.isDark ? 0.75 : 0.85,
                    )
                  : (palette.isGlass
                      ? palette.glassRimTop.withValues(
                          alpha: palette.isDark ? 0.28 : 0.85,
                        )
                      : (palette.hasGlow
                          ? palette.accent.withValues(alpha: 0.44)
                          : palette.line))),
          glowColor: palette.isProBasic
              ? Colors.transparent
              : (palette.isClay
                  ? palette.clayShadowDark
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.24)
                      : Colors.transparent)),
          palette: palette,
          minSize: palette.isProBasic
              ? const Size(0, 34)
              : const Size(0, 38),
          padding: palette.isProBasic
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          clayElevation: 1.5,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: _baseButtonStyle(
          background: palette.isProBasic
              ? Colors.transparent
              : ((palette.isClay || palette.isGlass)
                  ? palette.panelStrong
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.15)
                      : (palette.isDark
                          ? palette.surfaceHighest.withValues(alpha: 0.5)
                          : const Color(0xFFF1F3F6)))),
          foreground: palette.isProBasic
              ? palette.textMuted
              : (palette.hasGlow ? palette.accent : palette.textPrimary),
          borderColor: palette.isProBasic
              ? Colors.transparent
              : (palette.isClay
                  ? palette.line.withValues(
                      alpha: palette.isDark ? 0.65 : 0.75,
                    )
                  : (palette.isGlass
                      ? palette.glassRimTop.withValues(
                          alpha: palette.isDark ? 0.24 : 0.78,
                        )
                      : (palette.hasGlow
                          ? palette.accent.withValues(alpha: 0.4)
                          : palette.line))),
          glowColor: palette.isProBasic
              ? Colors.transparent
              : (palette.isClay
                  ? palette.clayShadowDark
                  : (palette.hasGlow
                      ? palette.accent.withValues(alpha: 0.28)
                      : Colors.transparent)),
          minSize: palette.isProBasic
              ? const Size(32, 32)
              : const Size(40, 38),
          padding: EdgeInsets.all(palette.isProBasic ? 6 : 8),
          palette: palette,
          clayElevation: 1.2,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.accentAlt,
        linearTrackColor: palette.hasGlow
            ? palette.accent.withValues(alpha: 0.2)
            : palette.line.withValues(alpha: 0.4),
      ),
    );
  }

  static BoxDecoration panelDecoration({bool active = false}) {
    final palette = _activePalette;
    if (palette.isProBasic) {
      return BoxDecoration(
        color: palette.panelStrong,
        borderRadius: BorderRadius.circular(palette.panelRadius),
        border: Border.all(
          color: active ? palette.lineStrong : palette.line,
          width: 1,
        ),
      );
    }
    if (palette.isClay) {
      return BoxDecoration(
        color: palette.panel,
        borderRadius: BorderRadius.circular(palette.panelRadius),
        border: Border.all(
          color: active
              ? palette.accent.withValues(alpha: 0.6)
              : palette.line.withValues(alpha: palette.isDark ? 0.55 : 0.65),
          width: 1,
        ),
        boxShadow: buildClayBoxShadows(palette, active: active),
      );
    }
    if (palette.isGlass) {
      final baseFill = glassPanelFill(palette);
      final sheenAlpha = (palette.isDark ? 0.14 : 0.42) * _glassGloss;
      final topTint = Color.alphaBlend(
        palette.glassSheen.withValues(alpha: sheenAlpha.clamp(0.0, 0.55)),
        baseFill,
      );
      return BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topTint, baseFill],
        ),
        borderRadius: BorderRadius.circular(palette.panelRadius),
        border: active
            ? Border.all(
                color: palette.accent.withValues(alpha: 0.72),
                width: 1.25,
              )
            : null,
        boxShadow: buildGlassBoxShadows(palette, active: active),
      );
    }

    final borderColor = palette.hasGlow
        ? palette.accent.withValues(alpha: active ? 0.82 : 0.32)
        : (active ? palette.accent : palette.line);

    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: switch (_activeChoice) {
          AppThemeChoice.cyber => const [
            Color(0xCC192130),
            Color(0xCC121B28),
            Color(0xB70E1622),
          ],
          AppThemeChoice.console => [
            palette.panel,
            palette.panelStrong,
          ],
          AppThemeChoice.defaultTheme => const [
            Colors.white,
            Colors.white,
          ],
          AppThemeChoice.clayLight ||
          AppThemeChoice.clayDark ||
          AppThemeChoice.glassLight ||
          AppThemeChoice.glassDark ||
          AppThemeChoice.proBasicLight ||
          AppThemeChoice.proBasicDark => [
            palette.panelStrong,
            palette.panel,
          ],
        },
      ),
      borderRadius: BorderRadius.circular(palette.panelRadius),
      border: Border.all(color: borderColor, width: 1),
      boxShadow: palette.hasGlow
          ? [
              BoxShadow(
                color: palette.accent.withValues(alpha: active ? 0.24 : 0.12),
                blurRadius: active ? 28 : 18,
                spreadRadius: active ? -4 : -8,
              ),
            ]
          : [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: palette.isDark ? 0.22 : 0.04,
                ),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
    );
  }

  static BoxDecoration gridShellDecoration({bool active = false}) {
    final palette = _activePalette;
    if (palette.isProBasic) {
      return BoxDecoration(
        color: active ? palette.surfaceHighest : palette.panelStrong,
        borderRadius: BorderRadius.circular(palette.cardRadius),
        border: Border.all(
          color: active ? palette.lineStrong : palette.line,
          width: 1,
        ),
      );
    }
    if (palette.isClay) {
      final topColor = active
          ? Color.alphaBlend(
              palette.accent.withValues(alpha: palette.isDark ? 0.16 : 0.1),
              palette.claySurfaceTop,
            )
          : palette.claySurfaceTop;
      final bottomColor = active
          ? Color.alphaBlend(
              palette.accentAlt.withValues(
                alpha: palette.isDark ? 0.12 : 0.07,
              ),
              palette.claySurfaceBottom,
            )
          : palette.claySurfaceBottom;

      return BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topColor, bottomColor],
        ),
        borderRadius: BorderRadius.circular(palette.cardRadius),
        border: Border.all(
          color: active
              ? palette.accent.withValues(alpha: 0.65)
              : (palette.isDark
                  ? palette.cardBorder
                  : palette.line.withValues(alpha: 0.55)),
          width: 1,
        ),
        boxShadow: buildClayBoxShadows(
          palette,
          active: active,
          compact: true,
        ),
      );
    }

    if (palette.isGlass) {
      final cardFill = glassCardFill(palette);
      final panelFill = glassPanelFill(palette);
      final glossBoost = (palette.isDark ? 0.10 : 0.22) * _glassGloss;
      final topBase = Color.alphaBlend(
        Colors.white.withValues(alpha: glossBoost.clamp(0.0, 0.35)),
        cardFill,
      );
      final topColor = active
          ? Color.alphaBlend(
              palette.accent.withValues(alpha: palette.isDark ? 0.18 : 0.11),
              topBase,
            )
          : topBase;
      final bottomColor = active
          ? Color.alphaBlend(
              palette.accentAlt.withValues(
                alpha: palette.isDark ? 0.14 : 0.08,
              ),
              panelFill,
            )
          : Color.lerp(cardFill, panelFill, 0.35)!;

      return BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topColor, bottomColor],
        ),
        borderRadius: BorderRadius.circular(palette.cardRadius),
        border: active
            ? Border.all(
                color: palette.accent.withValues(alpha: 0.72),
                width: 1.25,
              )
            : null,
        boxShadow: buildGlassBoxShadows(
          palette,
          active: active,
          compact: true,
        ),
      );
    }

    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: switch (_activeChoice) {
          AppThemeChoice.cyber => [
            const Color(0xCC1C2837),
            if (active)
              const Color(0xB3243952)
            else
              const Color(0xB3172433),
          ],
          AppThemeChoice.console => [
            active ? palette.surfaceHighest : palette.panelStrong,
            active
                ? palette.surfaceHighest.withValues(alpha: 0.92)
                : palette.panel,
          ],
          AppThemeChoice.defaultTheme => [
            active ? palette.accentSoft : const Color(0xFFFAFBFC),
            active ? Colors.white : Colors.white,
          ],
          AppThemeChoice.clayLight ||
          AppThemeChoice.clayDark ||
          AppThemeChoice.glassLight ||
          AppThemeChoice.glassDark ||
          AppThemeChoice.proBasicLight ||
          AppThemeChoice.proBasicDark => [
            palette.panelStrong,
            palette.panel,
          ],
        },
      ),
      borderRadius: BorderRadius.circular(palette.cardRadius),
      border: Border.all(
        color: active
            ? (palette.hasGlow
                ? palette.accent.withValues(alpha: 0.88)
                : palette.accent)
            : (palette.hasGlow
                ? palette.accent.withValues(alpha: 0.26)
                : palette.line.withValues(alpha: palette.isDark ? 0.72 : 0.85)),
      ),
      boxShadow: [
        if (palette.hasGlow)
          BoxShadow(
            color: palette.accent.withValues(alpha: active ? 0.24 : 0.1),
            blurRadius: active ? 24 : 14,
            spreadRadius: active ? -3 : -8,
          )
        else if (active)
          BoxShadow(
            color: palette.accent.withValues(alpha: 0.12),
            blurRadius: 10,
            spreadRadius: -2,
          ),
      ],
    );
  }

  static TextStyle uiTextStyle({
    double size = 12.5,
    Color? color,
    FontWeight weight = FontWeight.w500,
    double height = 1.35,
  }) {
    return TextStyle(
      fontSize: size,
      height: height,
      letterSpacing: 0.15,
      fontWeight: weight,
      color: color ?? _activePalette.textPrimary,
      fontFamily: 'Segoe UI Variable',
      fontFamilyFallback: const ['Inter', 'Segoe UI', 'Roboto'],
    );
  }

  static TextStyle dataTextStyle({
    double size = 12,
    Color? color,
    FontWeight weight = FontWeight.w500,
  }) {
    return _monoText(
      size: size,
      color: color ?? _activePalette.textPrimary,
      weight: weight,
    );
  }

  static TextStyle _uiText(
    ColorScheme scheme, {
    required double size,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) {
    return TextStyle(
      fontSize: size,
      height: 1.25,
      letterSpacing: 0.2,
      fontWeight: weight,
      color: color ?? scheme.onSurface,
      fontFamily: 'Segoe UI Variable',
      fontFamilyFallback: const ['Inter', 'Segoe UI', 'Roboto'],
    );
  }

  static TextStyle _monoText({
    required double size,
    required Color color,
    FontWeight weight = FontWeight.w500,
  }) {
    return TextStyle(
      fontSize: size,
      height: 1.3,
      letterSpacing: 0.15,
      fontWeight: weight,
      color: color,
      fontFamily: 'JetBrains Mono',
      fontFamilyFallback: const [
        'Fira Code',
        'Cascadia Mono',
        'Consolas',
        'Courier New',
      ],
    );
  }

  static OutlineInputBorder _inputBorder(
    Color color, {
    double radius = 8,
    double width = 1,
  }) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  static ButtonStyle _baseButtonStyle({
    required Color background,
    required Color foreground,
    required Color borderColor,
    required Color glowColor,
    required AppPalette palette,
    Size minSize = const Size(0, 38),
    EdgeInsets padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: 8,
    ),
    double clayElevation = 3.0,
  }) {
    return ButtonStyle(
      minimumSize: WidgetStateProperty.all(minSize),
      padding: WidgetStateProperty.all(padding),
      shape: WidgetStateProperty.all(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.controlRadius),
        ),
      ),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return foreground.withValues(alpha: 0.48);
        }
        return foreground;
      }),
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return background.withValues(alpha: palette.isClay ? 0.42 : 0.12);
        }
        if (states.contains(WidgetState.hovered)) {
          return background.withValues(alpha: 0.95);
        }
        return background;
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (palette.isClay && borderColor == Colors.transparent) {
          return BorderSide.none;
        }
        final alpha = states.contains(WidgetState.disabled) ? 0.18 : 1.0;
        return BorderSide(
          color: borderColor.withValues(alpha: alpha),
          width: 1,
        );
      }),
      textStyle: WidgetStateProperty.all(
        const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.25,
          fontFamily: 'Segoe UI Variable',
          fontFamilyFallback: ['Inter', 'Segoe UI', 'Roboto'],
        ),
      ),
      elevation: WidgetStateProperty.resolveWith((states) {
        if (palette.isClay) {
          if (states.contains(WidgetState.disabled)) return 0;
          if (states.contains(WidgetState.pressed)) {
            return (clayElevation * 0.22).clamp(0.5, 1.2);
          }
          if (states.contains(WidgetState.hovered)) {
            return clayElevation + 1.8;
          }
          return clayElevation;
        }
        if (palette.isGlass && glowColor != Colors.transparent) {
          if (states.contains(WidgetState.disabled)) return 0;
          if (states.contains(WidgetState.pressed)) return 0.5;
          if (states.contains(WidgetState.hovered)) return 3.0;
          return 1.8;
        }
        return 0;
      }),
      shadowColor: WidgetStateProperty.resolveWith((states) {
        if (palette.isClay || (palette.isGlass && glowColor != Colors.transparent)) {
          if (states.contains(WidgetState.disabled)) return Colors.transparent;
          return glowColor;
        }
        if (!palette.hasGlow) return Colors.transparent;
        if (states.contains(WidgetState.hovered)) return glowColor;
        return glowColor.withValues(alpha: glowColor.a * 0.6);
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered)) {
          return palette.hasGlow
              ? palette.accent.withValues(alpha: 0.1)
              : ((palette.isClay || palette.isGlass)
                  ? palette.accent.withValues(
                      alpha: palette.isDark ? 0.14 : 0.09,
                    )
                  : (palette.isDark
                      ? palette.accent.withValues(alpha: 0.12)
                      : const Color(0xFFE9EDF2)));
        }
        if (states.contains(WidgetState.pressed)) {
          return palette.hasGlow
              ? palette.accentAlt.withValues(alpha: 0.16)
              : ((palette.isClay || palette.isGlass)
                  ? palette.accentAlt.withValues(
                      alpha: palette.isDark ? 0.2 : 0.14,
                    )
                  : (palette.isDark
                      ? palette.accent.withValues(alpha: 0.2)
                      : const Color(0xFFDDE3EA)));
        }
        return null;
      }),
    );
  }
}
