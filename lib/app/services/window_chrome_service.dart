import 'dart:async';
import 'dart:io';

import 'package:app_management_center/app/services/app_settings_service.dart';
import 'package:app_management_center/app/services/theme_service.dart';
import 'package:app_management_center/app/theme/app_palette.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Platform target for the custom themed desktop window chrome.
enum WindowChromePlatform { none, macOS, windows }

/// Synchronizes the native macOS / Windows window frame and titlebar with the
/// active AMC theme and bridges custom titlebar interactions (drag, maximize,
/// minimize, close, system menu, fullscreen & focus state).
class WindowChromeService extends GetxService {
  WindowChromeService({
    required this.theme,
    this.settings,
    MethodChannel? channel,
    WindowChromePlatform? platformOverride,
  }) : _channel = channel ?? defaultChannel,
       _platformOverride = platformOverride;

  static const MethodChannel defaultChannel = MethodChannel(
    'amc/window_chrome',
  );

  final ThemeService theme;
  final AppSettingsService? settings;
  final MethodChannel _channel;
  final WindowChromePlatform? _platformOverride;

  final isCustomChromeActive = false.obs;
  final isMaximized = false.obs;
  final isFullScreen = false.obs;
  final isFocused = true.obs;

  Worker? _themeWorker;
  Worker? _glassWorker;

  WindowChromePlatform get platform {
    final override = _platformOverride;
    if (override != null) return override;
    if (kIsWeb) return WindowChromePlatform.none;
    if (Platform.isMacOS) return WindowChromePlatform.macOS;
    if (Platform.isWindows) return WindowChromePlatform.windows;
    return WindowChromePlatform.none;
  }

  bool get isSupportedDesktop => platform != WindowChromePlatform.none;
  bool get isMacOsChrome =>
      isCustomChromeActive.value && platform == WindowChromePlatform.macOS;
  bool get isWindowsChrome =>
      isCustomChromeActive.value && platform == WindowChromePlatform.windows;

  Future<WindowChromeService> init() async {
    if (!isSupportedDesktop) return this;

    _channel.setMethodCallHandler(_handleNativeCall);
    try {
      final state = await _channel.invokeMapMethod<String, Object?>(
        'initialize',
        _buildThemePayload(AppCyberTheme.paletteFor(theme.choice.value)),
      );
      if (state != null && state['supported'] == true) {
        isCustomChromeActive.value = true;
        _applyNativeState(state);
      }
    } on MissingPluginException {
      isCustomChromeActive.value = false;
    } on PlatformException {
      isCustomChromeActive.value = false;
    }

    _themeWorker = ever(theme.choice, (_) => unawaited(syncTheme()));
    final appSettings = settings;
    if (appSettings != null) {
      _glassWorker = ever(
        appSettings.glassTransparency,
        (_) => unawaited(syncTheme()),
      );
    }
    return this;
  }

  @override
  void onClose() {
    _themeWorker?.dispose();
    _glassWorker?.dispose();
    if (isSupportedDesktop) {
      _channel.setMethodCallHandler(null);
    }
    super.onClose();
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'stateChanged' && call.arguments is Map) {
      _applyNativeState(Map<String, Object?>.from(call.arguments as Map));
    }
    return null;
  }

  void _applyNativeState(Map<String, Object?> state) {
    if (state['maximized'] is bool) {
      isMaximized.value = state['maximized'] as bool;
    }
    if (state['fullScreen'] is bool) {
      isFullScreen.value = state['fullScreen'] as bool;
    }
    if (state['focused'] is bool) {
      isFocused.value = state['focused'] as bool;
    }
  }

  /// Builds the color + appearance payload pushed to AppKit (macOS) and DWM
  /// (Windows) whenever the active AMC theme changes.
  @visibleForTesting
  static Map<String, Object?> buildThemePayload(AppPalette palette) =>
      _buildThemePayload(palette);

  static Map<String, Object?> _buildThemePayload(AppPalette palette) {
    return <String, Object?>{
      'isDark': palette.isDark,
      'isGlass': palette.isGlass,
      'isClay': palette.isClay,
      'backgroundColor': palette.base.toARGB32(),
      'captionColor': (palette.isClay ? palette.panel : palette.panelStrong)
          .toARGB32(),
      'borderColor': (palette.isGlass ? palette.glassRimTop : palette.line)
          .toARGB32(),
      'textColor': palette.textPrimary.toARGB32(),
    };
  }

  Future<void> syncTheme() async {
    if (!isCustomChromeActive.value) return;
    final palette = AppCyberTheme.paletteFor(theme.choice.value);
    await _invokeVoid('applyTheme', _buildThemePayload(palette));
  }

  Future<void> startDrag() async {
    if (!isCustomChromeActive.value) return;
    await _invokeVoid('startDrag');
  }

  Future<void> minimize() async {
    if (!isCustomChromeActive.value) return;
    await _invokeVoid('minimize');
  }

  Future<void> toggleMaximize() async {
    if (!isCustomChromeActive.value) return;
    await _invokeVoid('toggleMaximize');
  }

  Future<void> close() async {
    if (!isCustomChromeActive.value) return;
    await _invokeVoid('close');
  }

  Future<void> showSystemMenu() async {
    if (!isWindowsChrome) return;
    await _invokeVoid('showSystemMenu');
  }

  Future<void> _invokeVoid(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Ignored in tests or platforms without custom window chrome.
    } on PlatformException {
      // Keep UI responsive even if the native window is transitioning.
    }
  }
}
