#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE="$ROOT/app/build/linux/x64/release/bundle"
INSTALL_DIR="$HOME/.local/share/opencam"
BIN_LINK="$HOME/.local/bin/opencam"
ICON_BASE="$HOME/.local/share/icons/hicolor"
APPS_DIR="$HOME/.local/share/applications"

if [ ! -x "$BUNDLE/opencam" ]; then
  echo "Linux release bundle not found at $BUNDLE/opencam — build it first." >&2
  exit 1
fi

mkdir -p "$HOME/.local/bin" "$ICON_BASE/scalable/apps" "$ICON_BASE/512x512/apps" "$ICON_BASE/256x256/apps" "$APPS_DIR"
rm -rf "${INSTALL_DIR}.new"
cp -a "$BUNDLE" "${INSTALL_DIR}.new"
rm -rf "$INSTALL_DIR"
mv "${INSTALL_DIR}.new" "$INSTALL_DIR"

ln -sf "$INSTALL_DIR/opencam" "$BIN_LINK"
cp "$ROOT/assets/opencam.svg" "$ICON_BASE/scalable/apps/dev.opencam.opencam.svg"
cp "$ROOT/assets/opencam.svg" "$ICON_BASE/scalable/apps/dev.opencam.OpenCam.svg"
if [ -f "$ROOT/assets/opencam-512.png" ]; then
  cp "$ROOT/assets/opencam-512.png" "$ICON_BASE/512x512/apps/dev.opencam.opencam.png"
  cp "$ROOT/assets/opencam-512.png" "$ICON_BASE/256x256/apps/dev.opencam.opencam.png"
fi

DESKTOP_CONTENT="[Desktop Entry]
Type=Application
Name=OpenCam
Comment=Cross-platform studio phone-to-PC webcam (QUIC, WGSL shaders, full-sensor, virtual cam)
Exec=$BIN_LINK
Icon=dev.opencam.opencam
Terminal=false
Categories=AudioVideo;Video;Photography;
StartupWMClass=dev.opencam.opencam
"

printf '%s' "$DESKTOP_CONTENT" > "$APPS_DIR/dev.opencam.opencam.desktop"
chmod +x "$APPS_DIR/dev.opencam.opencam.desktop"

if [ -d "$HOME/Desktop" ]; then
  printf '%s' "$DESKTOP_CONTENT" > "$HOME/Desktop/OpenCam.desktop"
  chmod +x "$HOME/Desktop/OpenCam.desktop"
fi

command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS_DIR" || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -f "$ICON_BASE" || true

echo "Installed OpenCam v2 -> $INSTALL_DIR ($BIN_LINK)"
