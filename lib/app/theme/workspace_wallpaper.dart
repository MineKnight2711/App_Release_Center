import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:flutter/material.dart';

/// Paints a custom local image file or one of AMC's built-in procedural artwork
/// wallpapers behind the main workspace, with optional blur and protective dim
/// scrim so translucent Glassmorphism panels shine cleanly over rich artwork.
class WorkspaceWallpaperLayer extends StatelessWidget {
  const WorkspaceWallpaperLayer({
    super.key,
    required this.preset,
    required this.customPath,
    required this.dim,
    required this.blur,
    required this.isDark,
  });

  final WorkspaceWallpaperPreset preset;
  final String customPath;
  final double dim;
  final double blur;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final baseLayer = _buildBaseWallpaper();
    if (baseLayer == null) return const SizedBox.shrink();

    return Stack(
      fit: StackFit.expand,
      children: [
        baseLayer,
        if (blur > 0.1)
          ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: const ColoredBox(color: Colors.transparent),
            ),
          ),
        if (dim > 0.005)
          ColoredBox(
            color: (isDark ? Colors.black : Colors.white).withValues(
              alpha: dim.clamp(0.0, 0.8),
            ),
          ),
      ],
    );
  }

  Widget? _buildBaseWallpaper() {
    if (preset == WorkspaceWallpaperPreset.none) return null;
    if (preset == WorkspaceWallpaperPreset.custom) {
      final path = customPath.trim();
      if (path.isEmpty) return null;
      final file = File(path);
      if (!file.existsSync()) return null;
      return Image.file(
        file,
        key: const Key('workspace-custom-wallpaper-image'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return CustomPaint(
      key: Key('workspace-preset-wallpaper-${preset.name}'),
      painter: WorkspaceWallpaperPainter(preset: preset, isDark: isDark),
      child: const SizedBox.expand(),
    );
  }
}

/// Procedural, GPU-friendly rich gradient + luminous ribbon artwork presets so
/// users can enjoy vivid wallpapers through Glassmorphism right out of the box.
class WorkspaceWallpaperPainter extends CustomPainter {
  const WorkspaceWallpaperPainter({
    required this.preset,
    required this.isDark,
  });

  final WorkspaceWallpaperPreset preset;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    final spec = _WallpaperSpec.forPreset(preset, isDark: isDark);

    // 1. Rich multi-stop diagonal background sky
    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: spec.skyColors,
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // 2. Sculpted luminous ambient globes
    for (final orb in spec.orbs) {
      final center = Offset(size.width * orb.cx, size.height * orb.cy);
      final radius = size.longestSide * orb.radiusFactor;
      final orbPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            orb.color,
            orb.color.withValues(alpha: orb.color.a * 0.35),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, orbPaint);
    }

    // 3. Flowing silk wave ribbon for unmistakable depth behind frosted glass
    final wavePath = Path()
      ..moveTo(0, size.height * 0.62)
      ..cubicTo(
        size.width * 0.28,
        size.height * 0.36,
        size.width * 0.62,
        size.height * 0.84,
        size.width,
        size.height * 0.46,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final wavePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: spec.waveColors,
      ).createShader(rect);
    canvas.drawPath(wavePath, wavePaint);

    // 4. Secondary translucent upper silk arc
    final upperArc = Path()
      ..moveTo(0, size.height * 0.24)
      ..cubicTo(
        size.width * 0.35,
        size.height * 0.04,
        size.width * 0.72,
        size.height * 0.42,
        size.width,
        size.height * 0.14,
      )
      ..lineTo(size.width, 0)
      ..lineTo(0, 0)
      ..close();
    final upperPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: spec.upperColors,
      ).createShader(rect);
    canvas.drawPath(upperArc, upperPaint);
  }

  @override
  bool shouldRepaint(covariant WorkspaceWallpaperPainter oldDelegate) {
    return preset != oldDelegate.preset || isDark != oldDelegate.isDark;
  }
}

class _WallpaperOrb {
  const _WallpaperOrb(this.cx, this.cy, this.radiusFactor, this.color);

  final double cx;
  final double cy;
  final double radiusFactor;
  final Color color;
}

class _WallpaperSpec {
  const _WallpaperSpec({
    required this.skyColors,
    required this.orbs,
    required this.waveColors,
    required this.upperColors,
  });

  final List<Color> skyColors;
  final List<_WallpaperOrb> orbs;
  final List<Color> waveColors;
  final List<Color> upperColors;

  factory _WallpaperSpec.forPreset(
    WorkspaceWallpaperPreset preset, {
    required bool isDark,
  }) {
    return switch (preset) {
      WorkspaceWallpaperPreset.auroraBoreal => isDark
          ? const _WallpaperSpec(
              skyColors: [
                Color(0xFF061529),
                Color(0xFF0A1F38),
                Color(0xFF171036),
              ],
              orbs: [
                _WallpaperOrb(0.18, 0.22, 0.46, Color(0xCC06B6D4)),
                _WallpaperOrb(0.82, 0.26, 0.44, Color(0xBB8B5CF6)),
                _WallpaperOrb(0.55, 0.78, 0.48, Color(0xB310B981)),
              ],
              waveColors: [Color(0x4514B8A6), Color(0x526366F1)],
              upperColors: [Color(0x4038BDF8), Color(0x001E1B4B)],
            )
          : const _WallpaperSpec(
              skyColors: [
                Color(0xFFCDE9FE),
                Color(0xFFDDE7FE),
                Color(0xFFE7D9FE),
              ],
              orbs: [
                _WallpaperOrb(0.20, 0.24, 0.46, Color(0xB838BDF8)),
                _WallpaperOrb(0.82, 0.25, 0.44, Color(0xA6A78BFA)),
                _WallpaperOrb(0.52, 0.80, 0.48, Color(0xA62DD4BF)),
              ],
              waveColors: [Color(0x5234D399), Color(0x52818CF8)],
              upperColors: [Color(0x4560A5FA), Color(0x00FFFFFF)],
            ),
      WorkspaceWallpaperPreset.sunsetHorizon => isDark
          ? const _WallpaperSpec(
              skyColors: [
                Color(0xFF1C1030),
                Color(0xFF2D1640),
                Color(0xFF141838),
              ],
              orbs: [
                _WallpaperOrb(0.22, 0.28, 0.48, Color(0xCCF97316)),
                _WallpaperOrb(0.76, 0.22, 0.44, Color(0xCCEC4899)),
                _WallpaperOrb(0.54, 0.82, 0.50, Color(0xB86366F1)),
              ],
              waveColors: [Color(0x52FB7185), Color(0x524F46E5)],
              upperColors: [Color(0x48F59E0B), Color(0x001E1030)],
            )
          : const _WallpaperSpec(
              skyColors: [
                Color(0xFFFDE2D2),
                Color(0xFFFAD8EC),
                Color(0xFFDCD8FD),
              ],
              orbs: [
                _WallpaperOrb(0.22, 0.26, 0.46, Color(0xC2FB923C)),
                _WallpaperOrb(0.78, 0.24, 0.44, Color(0xB8F472B6)),
                _WallpaperOrb(0.55, 0.82, 0.48, Color(0xA6818CF8)),
              ],
              waveColors: [Color(0x52F472B6), Color(0x52818CF8)],
              upperColors: [Color(0x45FDBA74), Color(0x00FFFFFF)],
            ),
      WorkspaceWallpaperPreset.deepOcean => isDark
          ? const _WallpaperSpec(
              skyColors: [
                Color(0xFF041226),
                Color(0xFF072340),
                Color(0xFF091B3A),
              ],
              orbs: [
                _WallpaperOrb(0.20, 0.20, 0.50, Color(0xCC0284C7)),
                _WallpaperOrb(0.84, 0.72, 0.48, Color(0xC414B8A6)),
                _WallpaperOrb(0.52, 0.36, 0.40, Color(0x9938BDF8)),
              ],
              waveColors: [Color(0x4A06B6D4), Color(0x551D4ED8)],
              upperColors: [Color(0x4038BDF8), Color(0x00041226)],
            )
          : const _WallpaperSpec(
              skyColors: [
                Color(0xFFBAE6FD),
                Color(0xFFCFFAFE),
                Color(0xFFDBEAFE),
              ],
              orbs: [
                _WallpaperOrb(0.22, 0.22, 0.48, Color(0xB80EA5E9)),
                _WallpaperOrb(0.82, 0.72, 0.46, Color(0xB314B8A6)),
                _WallpaperOrb(0.54, 0.36, 0.40, Color(0x993B82F6)),
              ],
              waveColors: [Color(0x522DD4BF), Color(0x5260A5FA)],
              upperColors: [Color(0x450EA5E9), Color(0x00FFFFFF)],
            ),
      WorkspaceWallpaperPreset.cosmicNebula ||
      WorkspaceWallpaperPreset.none ||
      WorkspaceWallpaperPreset.custom => isDark
          ? const _WallpaperSpec(
              skyColors: [
                Color(0xFF0E0922),
                Color(0xFF1A103D),
                Color(0xFF0A1734),
              ],
              orbs: [
                _WallpaperOrb(0.26, 0.26, 0.48, Color(0xCCA855F7)),
                _WallpaperOrb(0.76, 0.32, 0.46, Color(0xCC3B82F6)),
                _WallpaperOrb(0.46, 0.80, 0.46, Color(0xB8E879F9)),
              ],
              waveColors: [Color(0x4AC084FC), Color(0x5238BDF8)],
              upperColors: [Color(0x42818CF8), Color(0x000E0922)],
            )
          : const _WallpaperSpec(
              skyColors: [
                Color(0xFFE9D5FF),
                Color(0xFFDCE7FF),
                Color(0xFFFCE7F3),
              ],
              orbs: [
                _WallpaperOrb(0.26, 0.26, 0.46, Color(0xB8A855F7)),
                _WallpaperOrb(0.76, 0.30, 0.46, Color(0xB360A5FA)),
                _WallpaperOrb(0.48, 0.82, 0.46, Color(0xA6F472B6)),
              ],
              waveColors: [Color(0x52C084FC), Color(0x5260A5FA)],
              upperColors: [Color(0x42818CF8), Color(0x00FFFFFF)],
            ),
    };
  }
}
