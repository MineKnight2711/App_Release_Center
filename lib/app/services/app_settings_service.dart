import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/battery_progress_style.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Built-in or custom wallpaper options painted behind the main workspace.
enum WorkspaceWallpaperPreset {
  none,
  auroraBoreal,
  sunsetHorizon,
  deepOcean,
  cosmicNebula,
  custom,
}

extension WorkspaceWallpaperPresetMeta on WorkspaceWallpaperPreset {
  String get label {
    return switch (this) {
      WorkspaceWallpaperPreset.none => tr('wallpaper.none'),
      WorkspaceWallpaperPreset.auroraBoreal => tr('wallpaper.aurora'),
      WorkspaceWallpaperPreset.sunsetHorizon => tr('wallpaper.sunset'),
      WorkspaceWallpaperPreset.deepOcean => tr('wallpaper.ocean'),
      WorkspaceWallpaperPreset.cosmicNebula => tr('wallpaper.cosmic'),
      WorkspaceWallpaperPreset.custom => tr('wallpaper.custom'),
    };
  }
}

/// Local display preferences, independent of a project or signed-in account.
class AppSettingsService extends GetxService {
  static const fontScaleKey = 'app_font_scale';
  static const interfaceScaleKey = 'app_interface_scale';
  static const analyticsEnabledKey = 'app_analytics_enabled';
  static const glassTransparencyKey = 'app_glass_transparency';
  static const glassGlossKey = 'app_glass_gloss';
  static const glassBlurKey = 'app_glass_blur';
  static const wallpaperPresetKey = 'app_wallpaper_preset';
  static const wallpaperPathKey = 'app_wallpaper_path';
  static const wallpaperDimKey = 'app_wallpaper_dim';
  static const wallpaperBlurKey = 'app_wallpaper_blur';
  static const batteryProgressStyleKey = 'app_battery_progress_style';

  static const _defaultFontScale = 1.0;
  static const minFontScale = 0.8;
  static const maxFontScale = 1.6;
  static const minInterfaceScale = 0.8;
  static const maxInterfaceScale = 1.4;

  static const minGlassTransparency = 0.10;
  static const maxGlassTransparency = 0.88;
  static const defaultGlassTransparency = 0.62;

  static const minGlassGloss = 0.0;
  static const maxGlassGloss = 1.0;
  static const defaultGlassGloss = 0.65;

  static const minGlassBlur = 0.0;
  static const maxGlassBlur = 32.0;
  static const defaultGlassBlur = 16.0;

  static const minWallpaperDim = 0.0;
  static const maxWallpaperDim = 0.75;
  static const defaultWallpaperDim = 0.20;

  static const minWallpaperBlur = 0.0;
  static const maxWallpaperBlur = 20.0;
  static const defaultWallpaperBlur = 0.0;

  final fontScale = _defaultFontScale.obs;
  final interfaceScale = 1.0.obs;
  final analyticsEnabled = false.obs;
  final glassTransparency = defaultGlassTransparency.obs;
  final glassGloss = defaultGlassGloss.obs;
  final glassBlur = defaultGlassBlur.obs;
  final wallpaperPreset = WorkspaceWallpaperPreset.none.obs;
  final wallpaperPath = ''.obs;
  final wallpaperDim = defaultWallpaperDim.obs;
  final wallpaperBlur = defaultWallpaperBlur.obs;
  final batteryProgressStyle = BatteryProgressStyle.auto.obs;
  final saveError = ''.obs;
  late final SharedPreferences _preferences;
  Future<void> _pendingSave = Future<void>.value();

  bool get hasWallpaper =>
      wallpaperPreset.value != WorkspaceWallpaperPreset.none &&
      (wallpaperPreset.value != WorkspaceWallpaperPreset.custom ||
          wallpaperPath.value.trim().isNotEmpty);

  Future<AppSettingsService> init() async {
    _preferences = await SharedPreferences.getInstance();
    analyticsEnabled.value = _preferences.getBool(analyticsEnabledKey) ?? false;
    fontScale.value = _bounded(
      _preferences.get(fontScaleKey),
      minFontScale,
      maxFontScale,
      fallback: _defaultFontScale,
    );
    interfaceScale.value = _bounded(
      _preferences.get(interfaceScaleKey),
      minInterfaceScale,
      maxInterfaceScale,
      fallback: 1,
    );
    glassTransparency.value = _bounded(
      _preferences.get(glassTransparencyKey),
      minGlassTransparency,
      maxGlassTransparency,
      fallback: defaultGlassTransparency,
    );
    glassGloss.value = _bounded(
      _preferences.get(glassGlossKey),
      minGlassGloss,
      maxGlassGloss,
      fallback: defaultGlassGloss,
    );
    glassBlur.value = _bounded(
      _preferences.get(glassBlurKey),
      minGlassBlur,
      maxGlassBlur,
      fallback: defaultGlassBlur,
    );
    wallpaperPath.value = _preferences.getString(wallpaperPathKey) ?? '';
    wallpaperPreset.value = _presetFromKey(
      _preferences.getString(wallpaperPresetKey),
    );
    if (wallpaperPreset.value == WorkspaceWallpaperPreset.custom &&
        wallpaperPath.value.trim().isEmpty) {
      wallpaperPreset.value = WorkspaceWallpaperPreset.none;
    }
    wallpaperDim.value = _bounded(
      _preferences.get(wallpaperDimKey),
      minWallpaperDim,
      maxWallpaperDim,
      fallback: defaultWallpaperDim,
    );
    wallpaperBlur.value = _bounded(
      _preferences.get(wallpaperBlurKey),
      minWallpaperBlur,
      maxWallpaperBlur,
      fallback: defaultWallpaperBlur,
    );
    batteryProgressStyle.value = BatteryProgressStyle.fromPreference(
      _preferences.get(batteryProgressStyleKey),
    );
    _syncThemeGlass();
    return this;
  }

  Future<void> setFontScale(double value) => _set(
    fontScale,
    fontScaleKey,
    value.isFinite ? value : _defaultFontScale,
    minFontScale,
    maxFontScale,
  );

  Future<void> setAnalyticsEnabled(bool value) {
    analyticsEnabled.value = value;
    _pendingSave = _pendingSave.then((_) async {
      try {
        if (!await _preferences.setBool(analyticsEnabledKey, value)) {
          throw StateError('Cannot save analytics preference');
        }
        saveError.value = '';
      } catch (_) {
        // Fail closed: never start sharing after a failed preference write.
        analyticsEnabled.value = false;
        saveError.value = 'Chưa lưu được tùy chọn thống kê. Hãy thử lại.';
      }
    });
    return _pendingSave;
  }

  Future<void> setInterfaceScale(double value) => _set(
    interfaceScale,
    interfaceScaleKey,
    value,
    minInterfaceScale,
    maxInterfaceScale,
  );

  Future<void> setGlassTransparency(double value) {
    final future = _set(
      glassTransparency,
      glassTransparencyKey,
      value,
      minGlassTransparency,
      maxGlassTransparency,
    );
    _syncThemeGlass();
    return future;
  }

  Future<void> setGlassGloss(double value) {
    final future = _set(
      glassGloss,
      glassGlossKey,
      value,
      minGlassGloss,
      maxGlassGloss,
    );
    _syncThemeGlass();
    return future;
  }

  Future<void> setGlassBlur(double value) {
    final future = _set(
      glassBlur,
      glassBlurKey,
      value,
      minGlassBlur,
      maxGlassBlur,
    );
    _syncThemeGlass();
    return future;
  }

  Future<void> resetGlassEffects() async {
    await Future.wait([
      setGlassTransparency(defaultGlassTransparency),
      setGlassGloss(defaultGlassGloss),
      setGlassBlur(defaultGlassBlur),
    ]);
  }

  Future<void> setWallpaperPreset(WorkspaceWallpaperPreset preset) {
    wallpaperPreset.value = preset;
    _pendingSave = _pendingSave.then((_) async {
      try {
        if (!await _preferences.setString(wallpaperPresetKey, preset.name)) {
          throw StateError('Cannot save wallpaper preset');
        }
        saveError.value = '';
      } catch (_) {
        saveError.value = 'Chưa lưu được tùy chọn hình nền. Hãy thử lại.';
      }
    });
    return _pendingSave;
  }

  Future<void> setCustomWallpaper(String filePath) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return clearWallpaper();
    wallpaperPath.value = trimmed;
    wallpaperPreset.value = WorkspaceWallpaperPreset.custom;
    _pendingSave = _pendingSave.then((_) async {
      try {
        final okPath = await _preferences.setString(wallpaperPathKey, trimmed);
        final okPreset = await _preferences.setString(
          wallpaperPresetKey,
          WorkspaceWallpaperPreset.custom.name,
        );
        if (!okPath || !okPreset) {
          throw StateError('Cannot save custom wallpaper');
        }
        saveError.value = '';
      } catch (_) {
        saveError.value = 'Chưa lưu được hình nền đã chọn. Hãy thử lại.';
      }
    });
    return _pendingSave;
  }

  Future<void> clearWallpaper() {
    wallpaperPreset.value = WorkspaceWallpaperPreset.none;
    wallpaperPath.value = '';
    _pendingSave = _pendingSave.then((_) async {
      try {
        await _preferences.setString(
          wallpaperPresetKey,
          WorkspaceWallpaperPreset.none.name,
        );
        await _preferences.remove(wallpaperPathKey);
        saveError.value = '';
      } catch (_) {
        saveError.value = 'Chưa xoá được hình nền. Hãy thử lại.';
      }
    });
    return _pendingSave;
  }

  Future<void> setWallpaperDim(double value) => _set(
    wallpaperDim,
    wallpaperDimKey,
    value,
    minWallpaperDim,
    maxWallpaperDim,
  );

  Future<void> setWallpaperBlur(double value) => _set(
    wallpaperBlur,
    wallpaperBlurKey,
    value,
    minWallpaperBlur,
    maxWallpaperBlur,
  );

  Future<void> setBatteryProgressStyle(BatteryProgressStyle style) {
    batteryProgressStyle.value = style;
    _pendingSave = _pendingSave.then((_) async {
      try {
        if (!await _preferences.setString(batteryProgressStyleKey, style.name)) {
          throw StateError('Cannot save battery progress style');
        }
        saveError.value = '';
      } catch (_) {
        saveError.value = tr('battery.save_error');
      }
    });
    return _pendingSave;
  }

  Future<void> resetBatteryProgressStyle() =>
      setBatteryProgressStyle(BatteryProgressStyle.auto);

  Future<void> resetDisplay() async {
    await Future.wait([setFontScale(_defaultFontScale), setInterfaceScale(1)]);
  }

  void _syncThemeGlass() {
    AppCyberTheme.configureGlass(
      transparency: glassTransparency.value,
      gloss: glassGloss.value,
      blur: glassBlur.value,
    );
  }

  Future<void> _set(
    RxDouble target,
    String key,
    double value,
    double min,
    double max,
  ) {
    final next = _bounded(value, min, max, fallback: target.value);
    if (target.value == next && saveError.value.isEmpty) return _pendingSave;
    target.value = next;
    // Sliders can issue several writes before the first one completes.
    _pendingSave = _pendingSave.then((_) async {
      try {
        if (!await _preferences.setDouble(key, next)) {
          throw StateError('Không ghi được tùy chọn hiển thị.');
        }
        saveError.value = '';
      } catch (_) {
        saveError.value = 'Chưa lưu được thay đổi. Hãy thử lại.';
      }
    });
    return _pendingSave;
  }

  static WorkspaceWallpaperPreset _presetFromKey(String? key) {
    for (final preset in WorkspaceWallpaperPreset.values) {
      if (preset.name == key) return preset;
    }
    return WorkspaceWallpaperPreset.none;
  }

  static double _bounded(
    Object? value,
    double min,
    double max, {
    required double fallback,
  }) {
    if (value is! num || !value.isFinite) return fallback;
    return value.toDouble().clamp(min, max);
  }
}
