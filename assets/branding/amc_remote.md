# AMC Remote · Android

The temporary launcher icon in `amc_remote.png` was generated with the built-in ImageGen tool. Android uses the packaged resources under `android/app/src/main/res`, including the adaptive icon in `mipmap-anydpi-v26/ic_launcher.xml`. No generation step is needed for a normal Android build.

## Final prompt

Square Android launcher icon for AMC Remote. A bold folded upward arrow shaped like a capital A, electric mint and sky blue facets, with two small curved wireless signal arcs above its tip. Subtle sculpted highlights. Single centered symbol occupying 65% of the canvas, full-bleed deep midnight navy background with a soft indigo glow. Crisp minimal design readable at 48 px. No text, frame, rounded tile, border, mockup or shadow outside the symbol.

## Packaging

The Android assets were packaged with `flutter_launcher_icons` 0.14.4 using these settings from the project root.

```yaml
flutter_launcher_icons:
  android: true
  ios: false
  image_path: assets/branding/amc_remote.png
  adaptive_icon_background: "#020227"
  adaptive_icon_foreground: assets/branding/amc_remote.png
  adaptive_icon_foreground_inset: 14
```
