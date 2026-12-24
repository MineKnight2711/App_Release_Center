import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Refined Dark Soft-3D Claymorphism palette with Sky & Lavender accents.
///
/// Calm deep matte slate panels frame clean, subtly sculpted 3D cards with a
/// whisper-thin overhead rim light and grounded drop shadows — crisp, modern,
/// and easy on the eyes without plastic balloon glare.
const clayDarkPalette = AppPalette(
  // Surfaces
  base: Color(0xFF131722),
  panel: Color(0xFF1A1F2E),
  panelStrong: Color(0xFF232A3E),
  surfaceHighest: Color(0xFF2C354E),
  backdropGradient: [
    Color(0xFF191F30),
    Color(0xFF131722),
    Color(0xFF18172B),
  ],

  // Lines & borders
  line: Color(0xFF2B344D),
  lineStrong: Color(0xFF3C4766),
  focusRing: Color(0xFF60A5FA),
  cardBorder: Color(0x14D6E4FF),
  dialogBorder: Color(0x1FD6E4FF),

  // Accents — Luminous Sky & Lavender 3D
  accent: Color(0xFF60A5FA),
  accentSoft: Color(0x2460A5FA),
  accentBorder: Color(0x6660A5FA),
  accentAlt: Color(0xFFA78BFA),

  // Semantics
  success: Color(0xFF34D399),
  successSoft: Color(0x2434D399),
  successBorder: Color(0x6634D399),
  warning: Color(0xFFFBBF24),
  warningSoft: Color(0x24FBBF24),
  warningBorder: Color(0x66FBBF24),
  danger: Color(0xFFFB7185),
  dangerSoft: Color(0x24FB7185),
  dangerBorder: Color(0x66FB7185),
  info: Color(0xFFA78BFA),
  infoSoft: Color(0x24A78BFA),
  infoBorder: Color(0x66A78BFA),
  idle: Color(0xFF94A3C4),

  // Typography (WCAG AAA primary 15.8:1, AAA muted 8.5:1 on base)
  textPrimary: Color(0xFFEEF3FF),
  textMuted: Color(0xFFA6B5D6),
  textFaint: Color(0xFF7382A6),

  // Visual capabilities
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.60,
  brightness: Brightness.dark,

  // Overlays
  panelAlphaMuted: 0.78,
  dialogGlowColor: Color(0x6606080F),

  // Refined Soft-3D Clay tokens
  isClay: true,
  panelRadius: 16,
  cardRadius: 14,
  controlRadius: 10,
  clayShadowDark: Color(0x6B05070E),
  clayShadowLight: Color(0x0EC8DAFF),
  clayInnerHighlight: Color(0x1CDCE8FF),
  clayInnerShadow: Color(0x4A060811),
  claySurfaceTop: Color(0xFF272F46),
  claySurfaceBottom: Color(0xFF20273B),
  clayWell: Color(0xFF141825),
);
