#!/bin/bash
# Mac development preview only. Never installs over the Flutter app.
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Chạy tập lệnh này trên macOS.' >&2
  exit 1
fi
mode=${1:---demo}
case "$mode" in
  --demo|--measure|--build) ;;
  *) echo 'Usage: bash tool/amc_macos.sh [--demo|--measure|--build]' >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export CARGO_TARGET_DIR="$root/rust/target"
cargo build --manifest-path rust/Cargo.toml --release --locked
out=$(mktemp -d "$CARGO_TARGET_DIR/amc-preview.XXXXXXXX")
app="$out/AMC Rust Preview.app"
binary="$app/Contents/MacOS/amc-desktop"
assets="$root/macos/Runner/Assets.xcassets/AppIcon.appiconset"
icons="$out/AMC.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
install -m 755 "$CARGO_TARGET_DIR/release/amc-desktop" "$binary"
for n in 16 32 128 256 512; do
  cp "$assets/app_icon_$n.png" "$icons/icon_${n}x${n}.png"
  cp "$assets/app_icon_$((2*n)).png" "$icons/icon_${n}x${n}@2x.png"
done
/usr/bin/iconutil -c icns "$icons" -o "$app/Contents/Resources/AMC.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.amc.rust.preview</string>
  <key>CFBundleName</key><string>AMC Rust Preview</string>
  <key>CFBundleExecutable</key><string>amc-desktop</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AMC.icns</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict "$app"
echo "$out"
/usr/bin/du -sh "$app"
/usr/bin/find "$app" -type f -exec /usr/bin/stat -f '%z' {} + | /usr/bin/awk '{ sum += $1 } END {print "Bundle bytes",sum}'
/usr/bin/stat -f 'amc-desktop %z bytes' "$binary"
case "$mode" in
  --demo)
    /usr/bin/open -n "$app" --args --demo
    ;;
  --measure)
    for phase in immediate settled; do
      if [ "$phase" = settled ]; then
        "$binary" --benchmark "$out/$phase.json" --settled
      else
        "$binary" --benchmark "$out/$phase.json"
      fi
    done
    "$binary" --screenshots "$out/screens"
    cargo build --release --locked --manifest-path tool/amc_audit/Cargo.toml
    for phase in immediate settled; do
      "$CARGO_TARGET_DIR/release/amc-audit" "$out/$phase.json" | tee "$out/$phase.md"
    done
    echo "$out"
    ;;
esac
