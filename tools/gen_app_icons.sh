#!/usr/bin/env bash
# Regenerate every launcher, PWA, snap and Flatpak icon from the brand SVG.
# Requires rsvg-convert (librsvg). Keep the SVG as the single source of truth.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/brand/app_icon.svg"
render() {
  local size="$1" out="$2"
  mkdir -p "$(dirname "$out")"
  rsvg-convert -w "$size" -h "$size" "$SRC" -o "$out"
}
render 1024 "$ROOT/brand/app_icon.png"
render 256 "$ROOT/snap/gui/ephemeron.png"
render 256 "$ROOT/flatpak/ephemeron.png"
render 192 "$ROOT/app/web/icons/Icon-192.png"
render 1024 "$ROOT/app/web/icons/Icon-1024.png"
render 192 "$ROOT/app/web/favicon.png"
render 48 "$ROOT/app/android/app/src/main/res/mipmap-mdpi/ic_launcher.png"
render 72 "$ROOT/app/android/app/src/main/res/mipmap-hdpi/ic_launcher.png"
render 96 "$ROOT/app/android/app/src/main/res/mipmap-xhdpi/ic_launcher.png"
render 144 "$ROOT/app/android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png"
render 192 "$ROOT/app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
echo "icons regenerated from brand/app_icon.svg"
