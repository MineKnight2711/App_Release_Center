import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:flutter/material.dart';

/// Refined Light Soft-3D Claymorphism palette with Sky Blue & Lavender accents.
///
/// Calm matte pastel structural panels frame crisp ceramic-white 3D cards with
/// delicate overhead lighting and tight, clean shadows (never bloated/cloudy).
const clayLightPalette = AppPalette(
  // Surfaces
  base: Color(0xFFE5ECF6),
  panel: Color(0xFFF0F4FB),
  panelStrong: Color(0xFFFCFDFF),
  surfaceHighest: Color(0xFFE0E8F5),
  backdropGradient: [
    Color(0xFFECF1FA),
    Color(0xFFE5ECF6),
    Color(0xFFEAE7F7),
  ],

  // Lines & borders
  line: Color(0xFFD2DCEC),
  lineStrong: Color(0xFFBCCAE0),
  focusRing: Color(0xFF3B82F6),
  cardBorder: Color(0xCCFFFFFF),
  dialogBorder: Color(0xE6FFFFFF),

  // Accents — Sky & Lavender 3D
  accent: Color(0xFF3B82F6),
  accentSoft: Color(0x1F3B82F6),
  accentBorder: Color(0x663B82F6),
  accentAlt: Color(0xFF8B5CF6),

  // Semantics
  success: Color(0xFF0E9F6E),
  successSoft: Color(0xFFE4F7F0),
  successBorder: Color(0xFF9BE3C7),
  warning: Color(0xFFD97706),
  warningSoft: Color(0xFFFEF3DC),
  warningBorder: Color(0xFFFBD38D),
  danger: Color(0xFFE11D48),
  dangerSoft: Color(0xFFFFE8EE),
  dangerBorder: Color(0xFFFDA4AF),
  info: Color(0xFF7C5CFA),
  infoSoft: Color(0xFFEEE8FF),
  infoBorder: Color(0xFFC4B5FD),
  idle: Color(0xFF64748B),

  // Typography (WCAG AAA primary 13.5:1, AA+ muted 6.3:1 on base)
  textPrimary: Color(0xFF162033),
  textMuted: Color(0xFF475569),
  textFaint: Color(0xFF76869E),

  // Visual capabilities
  hasGlow: false,
  hasScanlines: false,
  hasCornerBrackets: false,
  pulseOnActive: false,
  scrimAlpha: 0.26,
  brightness: Brightness.light,

  // Overlays
  panelAlphaMuted: 0.90,
  dialogGlowColor: Color(0x24647B9E),

  // Refined Soft-3D Clay tokens
  isClay: true,
  panelRadius: 16,
  cardRadius: 14,
  controlRadius: 10,
  clayShadowDark: Color(0x2662799E),
  clayShadowLight: Color(0xB3FFFFFF),
  clayInnerHighlight: Color(0xC8FFFFFF),
  clayInnerShadow: Color(0x247D94BA),
  claySurfaceTop: Color(0xFFFFFFFF),
  claySurfaceBottom: Color(0xFFF5F8FD),
  clayWell: Color(0xFFE3EAF5),
);
