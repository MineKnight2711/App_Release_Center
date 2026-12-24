import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Light Frosted Glassmorphism palette in the Aurora Frost color family
/// (macOS Light / Apple Liquid Glass aesthetic).
///
/// Translucent crystal-white glass panes let soft cyan/lavender/teal aurora
/// light bleed gently through `BackdropFilter` while typography maintains WCAG
/// AAA contrast (>= 7.2:1).
const glassLightPalette = AppPalette(
  // Surfaces (semi-transparent frosted glass tiers)
  base: Color(0xFFDCE9F8),
  panel: Color(0xA6F7FBFF),
  panelStrong: Color(0xC8FFFFFF),
  surfaceHighest: Color(0xB8E2EEF9),
  backdropGradient: [
    Color(0xFFD5E9FB),
    Color(0xFFE4EEFB),
    Color(0xFFE6DDFB),
  ],

  // Lines & borders
  line: Color(0x8FB9CDE6),
  lineStrong: Color(0xB89EB9DB),
  focusRing: Color(0xFF0EA5E9),
  cardBorder: Color(0xCCFFFFFF),
  dialogBorder: Color(0xE6FFFFFF),

  // Accents — Aurora Frost (Ice Sky & Indigo-Violet)
  accent: Color(0xFF0EA5E9),
  accentSoft: Color(0x210EA5E9),
  accentBorder: Color(0x700EA5E9),
  accentAlt: Color(0xFF818CF8),

  // Semantics
  success: Color(0xFF0D9488),
  successSoft: Color(0x240D9488),
  successBorder: Color(0x700D9488),
  warning: Color(0xFFD97706),
  warningSoft: Color(0x24D97706),
  warningBorder: Color(0x70D97706),
  danger: Color(0xFFE11D48),
  dangerSoft: Color(0x24E11D48),
  dangerBorder: Color(0x70E11D48),
  info: Color(0xFF7C3AED),
  infoSoft: Color(0x217C3AED),
  infoBorder: Color(0x707C3AED),
  idle: Color(0xFF64748B),

  // Typography (WCAG AAA primary 14.7:1, AAA muted 7.25:1 on base)
  textPrimary: Color(0xFF0F172A),
  textMuted: Color(0xFF3B4A63),
  textFaint: Color(0xFF64748B),

  // Visual capabilities
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.24,
  brightness: Brightness.light,

  // Overlays
  panelAlphaMuted: 0.72,
  dialogGlowColor: Color(0x295070A0),

  // Glassmorphism tokens
  panelRadius: 18,
  cardRadius: 14,
  controlRadius: 11,
  isGlass: true,
  glassBlurSigma: 18,
  glassRimTop: Color(0xF2FFFFFF),
  glassRimBottom: Color(0x5EB8D4F5),
  glassSheen: Color(0x33FFFFFF),
  glassWell: Color(0x80D5E4F6),
  glassOrbPrimary: Color(0xFF38BDF8),
  glassOrbSecondary: Color(0xFFA78BFA),
  glassOrbTertiary: Color(0xFF2DD4BF),
);
