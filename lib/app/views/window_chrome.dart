import 'dart:async';

import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/services/app_locale_service.dart';
import 'package:app_management_center/app/services/window_chrome_service.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Reserved horizontal width on macOS for the 3 native traffic light buttons
/// centered inside the 52px unified top bar (collapses to 0 in fullscreen).
const double kMacOsTrafficLightsWidth = 74;

/// Total width of the 3 Windows custom caption controls (`Minimize`, `Maximize`,
/// `Close`) rendered at the far right of the unified top bar.
const double kWindowsCaptionControlsWidth = 126;

/// Wraps a header/titlebar area so dragging any empty space moves the native
/// window, double-clicking maximizes/zooms, and right-clicking on Windows opens
/// the native window system menu — while child interactive controls still win
/// clicks normally.
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<WindowChromeService>()) return child;
    final chrome = Get.find<WindowChromeService>();
    return Obx(() {
      if (!chrome.isCustomChromeActive.value) return child;
      return GestureDetector(
        key: const Key('window-drag-area'),
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => unawaited(chrome.startDrag()),
        onDoubleTap: () => unawaited(chrome.toggleMaximize()),
        onSecondaryTapDown: chrome.isWindowsChrome
            ? (_) => unawaited(chrome.showSystemMenu())
            : null,
        child: child,
      );
    });
  }
}

/// Reserves clean horizontal breathing room on the left edge of the unified
/// top bar on macOS so native traffic lights sit comfortably inside the themed
/// chrome without colliding with the AMC brand mark.
class MacOsTrafficLightInset extends StatelessWidget {
  const MacOsTrafficLightInset({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<WindowChromeService>()) {
      return const SizedBox.shrink();
    }
    final chrome = Get.find<WindowChromeService>();
    return Obx(() {
      final showInset = chrome.isMacOsChrome && !chrome.isFullScreen.value;
      return AnimatedContainer(
        key: const Key('macos-traffic-light-inset'),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        width: showInset ? kMacOsTrafficLightsWidth : 0,
      );
    });
  }
}

/// Theme-synchronized Windows caption buttons (`Minimize`, `Maximize/Restore`,
/// `Close`) rendered seamlessly inside the unified top bar on Windows desktop.
class WindowsCaptionButtons extends StatelessWidget {
  const WindowsCaptionButtons({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<WindowChromeService>()) {
      return const SizedBox.shrink();
    }
    final chrome = Get.find<WindowChromeService>();
    return Obx(() {
      AppLocaleService.currentLanguage;
      if (!chrome.isWindowsChrome) return const SizedBox.shrink();
      final maximized = chrome.isMaximized.value;
      final focused = chrome.isFocused.value;
      final palette = AppCyberTheme.palette;

      return Padding(
        key: const Key('windows-caption-buttons'),
        padding: EdgeInsets.only(left: compact ? 4 : 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact)
              Container(
                width: 1,
                height: 20,
                margin: const EdgeInsets.only(right: 6),
                color: palette.isGlass
                    ? palette.glassRimTop.withValues(alpha: 0.45)
                    : palette.line.withValues(alpha: 0.7),
              ),
            _WindowCaptionButton(
              key: const Key('window-minimize-btn'),
              tooltip: tr('window.minimize'),
              kind: _CaptionGlyphKind.minimize,
              focused: focused,
              palette: palette,
              onPressed: () => unawaited(chrome.minimize()),
            ),
            const SizedBox(width: 2),
            _WindowCaptionButton(
              key: const Key('window-maximize-btn'),
              tooltip: maximized ? tr('window.restore') : tr('window.maximize'),
              kind: maximized
                  ? _CaptionGlyphKind.restore
                  : _CaptionGlyphKind.maximize,
              focused: focused,
              palette: palette,
              onPressed: () => unawaited(chrome.toggleMaximize()),
            ),
            const SizedBox(width: 2),
            _WindowCaptionButton(
              key: const Key('window-close-btn'),
              tooltip: tr('window.close'),
              kind: _CaptionGlyphKind.close,
              isClose: true,
              focused: focused,
              palette: palette,
              onPressed: () => unawaited(chrome.close()),
            ),
          ],
        ),
      );
    });
  }
}

/// Minimal frameless window chrome strip for standalone pre-home screens
/// (`LoginView`, `TeamSetupView`, `_AuthLoadingView`, `_LockScreen`) so there
/// is never a jarring OS titlebar even before the user signs in.
class StandaloneWindowTitleBar extends StatelessWidget {
  const StandaloneWindowTitleBar({super.key, this.title = 'App Management Center'});

  final String title;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<WindowChromeService>()) {
      return const SizedBox.shrink();
    }
    final chrome = Get.find<WindowChromeService>();
    return Obx(() {
      if (!chrome.isCustomChromeActive.value) {
        return const SizedBox.shrink();
      }
      final palette = AppCyberTheme.palette;
      return SizedBox(
        key: const Key('standalone-window-title-bar'),
        height: 44,
        child: WindowDragArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                const MacOsTrafficLightInset(),
                if (!chrome.isMacOsChrome) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: Image.asset(
                      'assets/images/amc_logo.png',
                      width: 18,
                      height: 18,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.high,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.rocket_launch_rounded,
                        size: 14,
                        color: palette.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    title,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.8,
                      weight: FontWeight.w700,
                      color: AppCyberTheme.textMuted,
                    ),
                  ),
                ],
                const Spacer(),
                const WindowsCaptionButtons(compact: true),
              ],
            ),
          ),
        ),
      );
    });
  }
}

enum _CaptionGlyphKind { minimize, maximize, restore, close }

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    super.key,
    required this.tooltip,
    required this.kind,
    required this.focused,
    required this.palette,
    required this.onPressed,
    this.isClose = false,
  });

  final String tooltip;
  final _CaptionGlyphKind kind;
  final bool focused;
  final AppPalette palette;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final radius = palette.isClay ? 9.0 : (palette.isGlass ? 8.0 : 7.0);

    Color background = Colors.transparent;
    if (widget.isClose) {
      if (_pressed) {
        background = const Color(0xFFC42B1C);
      } else if (_hovered) {
        background = const Color(0xFFE81123);
      }
    } else {
      if (_pressed) {
        background = palette.textPrimary.withValues(
          alpha: palette.isDark ? 0.16 : 0.12,
        );
      } else if (_hovered) {
        background = palette.textPrimary.withValues(
          alpha: palette.isDark ? 0.10 : 0.07,
        );
      }
    }

    final iconColor = widget.isClose && (_hovered || _pressed)
        ? Colors.white
        : palette.textPrimary.withValues(
            alpha: widget.focused ? (_hovered ? 1.0 : 0.84) : 0.45,
          );

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) {
            setState(() => _pressed = false);
            widget.onPressed();
          },
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 36,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: CustomPaint(
              size: const Size(11, 11),
              painter: _WindowCaptionGlyphPainter(
                kind: widget.kind,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowCaptionGlyphPainter extends CustomPainter {
  const _WindowCaptionGlyphPainter({required this.kind, required this.color});

  final _CaptionGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case _CaptionGlyphKind.minimize:
        final y = size.height * 0.55;
        canvas.drawLine(Offset(1, y), Offset(size.width - 1, y), paint);
        break;
      case _CaptionGlyphKind.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(1, 1, size.width - 2, size.height - 2),
            const Radius.circular(1.5),
          ),
          paint,
        );
        break;
      case _CaptionGlyphKind.restore:
        // Front window square
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(1, 3, size.width - 4, size.height - 4),
            const Radius.circular(1.3),
          ),
          paint,
        );
        // Back peeking top & right edges
        final backPath = Path()
          ..moveTo(3.2, 3)
          ..lineTo(3.2, 1.5)
          ..quadraticBezierTo(3.2, 1, 3.8, 1)
          ..lineTo(size.width - 1.5, 1)
          ..quadraticBezierTo(size.width - 1, 1, size.width - 1, 1.6)
          ..lineTo(size.width - 1, size.height - 3.2)
          ..lineTo(size.width - 3, size.height - 3.2);
        canvas.drawPath(backPath, paint);
        break;
      case _CaptionGlyphKind.close:
        canvas.drawLine(
          const Offset(1.2, 1.2),
          Offset(size.width - 1.2, size.height - 1.2),
          paint,
        );
        canvas.drawLine(
          Offset(size.width - 1.2, 1.2),
          Offset(1.2, size.height - 1.2),
          paint,
        );
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _WindowCaptionGlyphPainter oldDelegate) {
    return oldDelegate.kind != kind || oldDelegate.color != color;
  }
}
