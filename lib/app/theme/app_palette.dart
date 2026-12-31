import 'package:flutter/material.dart';

/// Immutable design tokens representing a complete visual theme for the
/// App Management Center dashboard.
class AppPalette {
  const AppPalette({
    // Surfaces
    required this.base,
    required this.panel,
    required this.panelStrong,
    required this.surfaceHighest,
    required this.backdropGradient,

    // Lines & borders
    required this.line,
    required this.lineStrong,
    required this.focusRing,
    required this.cardBorder,
    required this.dialogBorder,

    // Accents
    required this.accent,
    required this.accentSoft,
    required this.accentBorder,
    required this.accentAlt,

    // Semantics
    required this.success,
    required this.successSoft,
    required this.successBorder,
    required this.warning,
    required this.warningSoft,
    required this.warningBorder,
    required this.danger,
    required this.dangerSoft,
    required this.dangerBorder,
    required this.info,
    required this.infoSoft,
    required this.infoBorder,
    required this.idle,

    // Typography
    required this.textPrimary,
    required this.textMuted,
    required this.textFaint,

    // Visual capabilities
    required this.hasGlow,
    required this.hasScanlines,
    required this.hasCornerBrackets,
    required this.pulseOnActive,
    required this.scrimAlpha,
    required this.brightness,

    // Repeated alphas & overlay helpers
    required this.panelAlphaMuted,
    required this.dialogGlowColor,

    // Claymorphism 3D surface capabilities (defaults keep flat/cyber themes unchanged)
    this.isClay = false,
    this.panelRadius = 10,
    this.cardRadius = 9,
    this.controlRadius = 8,
    this.clayShadowDark = Colors.transparent,
    this.clayShadowLight = Colors.transparent,
    this.clayInnerHighlight = Colors.transparent,
    this.clayInnerShadow = Colors.transparent,
    this.claySurfaceTop = Colors.transparent,
    this.claySurfaceBottom = Colors.transparent,
    this.clayWell = Colors.transparent,

    // Glassmorphism surface capabilities (defaults keep other themes unchanged)
    this.isGlass = false,
    this.glassBlurSigma = 0,
    this.glassRimTop = Colors.transparent,
    this.glassRimBottom = Colors.transparent,
    this.glassSheen = Colors.transparent,
    this.glassWell = Colors.transparent,
    this.glassOrbPrimary = Colors.transparent,
    this.glassOrbSecondary = Colors.transparent,
    this.glassOrbTertiary = Colors.transparent,

    // Pro Basic ultra-minimal surface & layout capability
    this.isProBasic = false,
  });

  // Surfaces
  final Color base;
  final Color panel;
  final Color panelStrong;
  final Color surfaceHighest;
  final List<Color> backdropGradient;

  // Lines & borders
  final Color line;
  final Color lineStrong;
  final Color focusRing;
  final Color cardBorder;
  final Color dialogBorder;

  // Accents
  final Color accent;
  final Color accentSoft;
  final Color accentBorder;
  final Color accentAlt;

  // Semantics
  final Color success;
  final Color successSoft;
  final Color successBorder;
  final Color warning;
  final Color warningSoft;
  final Color warningBorder;
  final Color danger;
  final Color dangerSoft;
  final Color dangerBorder;
  final Color info;
  final Color infoSoft;
  final Color infoBorder;
  final Color idle;

  // Typography
  final Color textPrimary;
  final Color textMuted;
  final Color textFaint;

  // Visual capabilities
  final bool hasGlow;
  final bool hasScanlines;
  final bool hasCornerBrackets;
  final bool pulseOnActive;
  final double scrimAlpha;
  final Brightness brightness;

  // Overlays
  final double panelAlphaMuted;
  final Color dialogGlowColor;

  // Claymorphism 3D surface capabilities
  final bool isClay;
  final double panelRadius;
  final double cardRadius;
  final double controlRadius;
  final Color clayShadowDark;
  final Color clayShadowLight;
  final Color clayInnerHighlight;
  final Color clayInnerShadow;
  final Color claySurfaceTop;
  final Color claySurfaceBottom;
  final Color clayWell;

  // Glassmorphism surface capabilities
  final bool isGlass;
  final double glassBlurSigma;
  final Color glassRimTop;
  final Color glassRimBottom;
  final Color glassSheen;
  final Color glassWell;
  final Color glassOrbPrimary;
  final Color glassOrbSecondary;
  final Color glassOrbTertiary;

  // Pro Basic ultra-minimal capability (triggers streamlined flat UX layouts)
  final bool isProBasic;

  bool get isDark => brightness == Brightness.dark;
}
