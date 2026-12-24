import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Dark Frosted Glassmorphism palette in the Aurora Frost color family
/// (macOS Dark / VisionOS smoked crystal aesthetic).
///
/// Smoked midnight-blue translucent panes float over glowing cyan/indigo/orchid
/// aurora blooms with razor-crisp refractive edges and WCAG AAA legibility.
const glassDarkPalette = AppPalette(
  // Surfaces (smoked translucent midnight glass)
  base: Color(0xFF090E1C),
  panel: Color(0x94141E36),
  panelStrong: Color(0xA81B2744),
  surfaceHighest: Color(0xB8243458),
  backdropGradient: [
    Color(0xFF0A162C),
    Color(0xFF090E1C),
    Color(0xFF170F2D),
  ],

  // Lines & borders
  line: Color(0x4794B4E8),
  lineStrong: Color(0x6BA9C7F5),
  focusRing: Color(0xFF38BDF8),
  cardBorder: Color(0x36D8ECFF),
  dialogBorder: Color(0x4AD8ECFF),

  // Accents — Luminous Aurora Frost (Ice Cyan & Orchid-Violet)
  accent: Color(0xFF38BDF8),
  accentSoft: Color(0x2638BDF8),
  accentBorder: Color(0x7838BDF8),
  accentAlt: Color(0xFFC084FC),

  // Semantics
  success: Color(0xFF2DD4BF),
  successSoft: Color(0x242DD4BF),
  successBorder: Color(0x702DD4BF),
  warning: Color(0xFFFBBF24),
  warningSoft: Color(0x24FBBF24),
  warningBorder: Color(0x70FBBF24),
  danger: Color(0xFFFB7185),
  dangerSoft: Color(0x24FB7185),
  dangerBorder: Color(0x70FB7185),
  info: Color(0xFF818CF8),
  infoSoft: Color(0x24818CF8),
  infoBorder: Color(0x70818CF8),
  idle: Color(0xFF94A8CC),

  // Typography (WCAG AAA primary 17.9:1, AAA muted 9.65:1 on base)
  textPrimary: Color(0xFFF0F6FF),
  textMuted: Color(0xFFA6B8D8),
  textFaint: Color(0xFF7084AA),

  // Visual capabilities
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.56,
  brightness: Brightness.dark,

  // Overlays
  panelAlphaMuted: 0.62,
  dialogGlowColor: Color(0x73020612),

  // Glassmorphism tokens
  panelRadius: 18,
  cardRadius: 14,
  controlRadius: 11,
  isGlass: true,
  glassBlurSigma: 18,
  glassRimTop: Color(0x4DE0F2FF),
  glassRimBottom: Color(0x1C818CF8),
  glassSheen: Color(0x14FFFFFF),
  glassWell: Color(0x8C070C18),
  glassOrbPrimary: Color(0xFF38BDF8),
  glassOrbSecondary: Color(0xFF818CF8),
  glassOrbTertiary: Color(0xFFC084FC),
);
