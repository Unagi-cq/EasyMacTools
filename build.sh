#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# The app has no package dependencies. Compile directly with the installed Swift toolchain.
# Keep compiler outputs inside this project.
export CLANG_MODULE_CACHE_PATH="$PWD/.build/easymactools-module-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH" .build/release
ARCH="${ARCH:-$(uname -m)}"
BIN_DIR=".build/release"
swiftc -O -parse-as-library -target "$ARCH-apple-macosx13.0" \
    -sdk "$(xcrun --show-sdk-path)" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Sources/EasyMacTools/*.swift -o "$BIN_DIR/EasyMacTools" "$@"
APP="dist/EasyMacTools.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/EasyMacTools" "$APP/Contents/MacOS/EasyMacTools"
cp Info.plist "$APP/Contents/Info.plist"
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Supply a stable, trusted signing identity to retain grants across compatible builds.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
codesign --force --sign "$SIGN_IDENTITY" "$APP"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "Note: ad-hoc signing; macOS may require re-authorization after rebuilding."
fi
codesign --verify --strict "$APP"
echo "Built: $(pwd)/$APP"
