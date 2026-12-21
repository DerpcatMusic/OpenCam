#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SVG="$ROOT/assets/opencam.svg"
PNG_1024="$ROOT/assets/opencam.png"

render() {
  local size="$1"
  local out="$2"
  mkdir -p "$(dirname "$out")"
  rsvg-convert -w "$size" -h "$size" "$SVG" -o "$out"
}

# Master 1024px PNG (for GitHub README & icon generation)
render 1024 "$PNG_1024"
render 512 "$ROOT/assets/opencam-512.png"

# Android mipmap launcher icons
ANDROID_RES="$ROOT/app/android/app/src/main/res"
render 48  "$ANDROID_RES/mipmap-mdpi/ic_launcher.png"
render 72  "$ANDROID_RES/mipmap-hdpi/ic_launcher.png"
render 96  "$ANDROID_RES/mipmap-xhdpi/ic_launcher.png"
render 144 "$ANDROID_RES/mipmap-xxhdpi/ic_launcher.png"
render 192 "$ANDROID_RES/mipmap-xxxhdpi/ic_launcher.png"

# macOS AppIcon.appiconset
MAC_ICONS="$ROOT/app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
for s in 16 32 64 128 256 512 1024; do
  render "$s" "$MAC_ICONS/app_icon_${s}.png"
done

# iOS AppIcon.appiconset (opaque square required by Apple App Store; composite onto #111318)
IOS_ICONS="$ROOT/app/ios/Runner/Assets.xcassets/AppIcon.appiconset"
render_ios() {
  local size="$1"
  local out="$2"
  magick "$PNG_1024" -background "#111318" -alpha remove -alpha off -resize "${size}x${size}" "$out"
}
render_ios 20   "$IOS_ICONS/Icon-App-20x20@1x.png"
render_ios 40   "$IOS_ICONS/Icon-App-20x20@2x.png"
render_ios 60   "$IOS_ICONS/Icon-App-20x20@3x.png"
render_ios 29   "$IOS_ICONS/Icon-App-29x29@1x.png"
render_ios 58   "$IOS_ICONS/Icon-App-29x29@2x.png"
render_ios 87   "$IOS_ICONS/Icon-App-29x29@3x.png"
render_ios 40   "$IOS_ICONS/Icon-App-40x40@1x.png"
render_ios 80   "$IOS_ICONS/Icon-App-40x40@2x.png"
render_ios 120  "$IOS_ICONS/Icon-App-40x40@3x.png"
render_ios 120  "$IOS_ICONS/Icon-App-60x60@2x.png"
render_ios 180  "$IOS_ICONS/Icon-App-60x60@3x.png"
render_ios 76   "$IOS_ICONS/Icon-App-76x76@1x.png"
render_ios 152  "$IOS_ICONS/Icon-App-76x76@2x.png"
render_ios 167  "$IOS_ICONS/Icon-App-83.5x83.5@2x.png"
render_ios 1024 "$IOS_ICONS/Icon-App-1024x1024@1x.png"

# Windows multi-resolution .ico (16, 24, 32, 48, 64, 128, 256)
WIN_ICO="$ROOT/app/windows/runner/resources/app_icon.ico"
magick "$PNG_1024" -define icon:auto-resize=256,128,64,48,32,24,16 "$WIN_ICO"

echo "Generated all OpenCam platform icons from $SVG"
