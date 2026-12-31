import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Ultra-minimal monochrome Light palette for AMC Pro ("Pro Basic Sáng").
///
/// Zero gradients, zero decorative shadows, hairline 1px separation,
/// pure monochrome ink accent (#111113) on crisp white (#FFFFFF).
const proBasicLightPalette = AppPalette(
  // Surfaces
  base: Color(0xFFFFFFFF),
  panel: Color(0xFFFAFAFA),
  panelStrong: Color(0xFFFFFFFF),
  surfaceHighest: Color(0xFFF4F4F5),
  backdropGradient: [Color(0xFFFFFFFF), Color(0xFFFFFFFF)],

  // Lines & borders (hairline 1px)
  line: Color(0xFFE4E4E7),
  lineStrong: Color(0xFFD4D4D8),
  focusRing: Color(0xFF18181B),
  cardBorder: Color(0xFFE4E4E7),
  dialogBorder: Color(0xFFD4D4D8),

  // Monochrome Accent (single ink accent)
  accent: Color(0xFF111113),
  accentSoft: Color(0xFFF4F4F5),
  accentBorder: Color(0xFFD4D4D8),
  accentAlt: Color(0xFF3F3F46),

  // Semantics (restrained, WCAG AA >= 4.5:1, used only for status cues)
  success: Color(0xFF15803D),
  successSoft: Color(0xFFF0FDF4),
  successBorder: Color(0xFFBBF7D0),
  warning: Color(0xFFB45309),
  warningSoft: Color(0xFFFFFBEB),
  warningBorder: Color(0xFFFDE68A),
  danger: Color(0xFFB91C1C),
  dangerSoft: Color(0xFFFEF2F2),
  dangerBorder: Color(0xFFFECACA),
  info: Color(0xFF27272A),
  infoSoft: Color(0xFFF4F4F5),
  infoBorder: Color(0xFFD4D4D8),
  idle: Color(0xFF71717A),

  // Typography (high-contrast monochrome hierarchy)
  textPrimary: Color(0xFF09090B),
  textMuted: Color(0xFF52525B),
  textFaint: Color(0xFF71717A),

  // Visual capabilities — strictly zero ornamentation
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.25,
  brightness: Brightness.light,

  // Overlays
  panelAlphaMuted: 1.0,
  dialogGlowColor: Color(0x0F000000),

  // Pro Basic ultra-minimal surface capabilities
  isProBasic: true,
  panelRadius: 0,
  cardRadius: 6,
  controlRadius: 6,
);
