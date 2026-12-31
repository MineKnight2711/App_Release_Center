import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Ultra-minimal monochrome Dark palette for AMC Pro ("Pro Basic Tối").
///
/// Zero gradients, zero decorative shadows, hairline 1px separation,
/// crisp off-white monochrome accent (#F4F4F5) on obsidian (#09090B).
const proBasicDarkPalette = AppPalette(
  // Surfaces
  base: Color(0xFF09090B),
  panel: Color(0xFF111113),
  panelStrong: Color(0xFF141417),
  surfaceHighest: Color(0xFF1E1E22),
  backdropGradient: [Color(0xFF09090B), Color(0xFF09090B)],

  // Lines & borders (hairline 1px)
  line: Color(0xFF242428),
  lineStrong: Color(0xFF34343A),
  focusRing: Color(0xFFF4F4F5),
  cardBorder: Color(0xFF242428),
  dialogBorder: Color(0xFF34343A),

  // Monochrome Accent (single crisp chalk accent)
  accent: Color(0xFFF4F4F5),
  accentSoft: Color(0xFF1E1E22),
  accentBorder: Color(0xFF3F3F46),
  accentAlt: Color(0xFFA1A1AA),

  // Semantics (restrained, WCAG AA >= 4.5:1, used only for status cues)
  success: Color(0xFF4ADE80),
  successSoft: Color(0xFF11241A),
  successBorder: Color(0xFF1F4B32),
  warning: Color(0xFFFBBF24),
  warningSoft: Color(0xFF261E0D),
  warningBorder: Color(0xFF523C14),
  danger: Color(0xFFF87171),
  dangerSoft: Color(0xFF2A1416),
  dangerBorder: Color(0xFF5C2327),
  info: Color(0xFFD4D4D8),
  infoSoft: Color(0xFF1E1E22),
  infoBorder: Color(0xFF3F3F46),
  idle: Color(0xFF8A8A94),

  // Typography (high-contrast monochrome hierarchy)
  textPrimary: Color(0xFFFAFAFA),
  textMuted: Color(0xFFA1A1AA),
  textFaint: Color(0xFF82828C),

  // Visual capabilities — strictly zero ornamentation
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.65,
  brightness: Brightness.dark,

  // Overlays
  panelAlphaMuted: 1.0,
  dialogGlowColor: Color(0x28000000),

  // Pro Basic ultra-minimal surface capabilities
  isProBasic: true,
  panelRadius: 0,
  cardRadius: 6,
  controlRadius: 6,
);
