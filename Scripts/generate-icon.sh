#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the approved PNG as the master for both the Mac app and the website.
mkdir -p .build docs/assets
work="$(mktemp -d "$PWD/.build/icon-build.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
iconset="$work/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size*2))
    sips -z "$retina" "$retina" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$work/AppIcon.icns"
cp "$work/AppIcon.icns" Assets/AppIcon.icns
cp "$iconset/icon_256x256.png" docs/assets/app-icon.png
