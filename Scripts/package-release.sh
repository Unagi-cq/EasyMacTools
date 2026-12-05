#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/EasyMacTools.app"
ARCH="${ARCH:-$(uname -m)}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
RELEASE_TAG="${RELEASE_TAG:-v$VERSION}"
if [[ "$RELEASE_TAG" != "v$VERSION" || ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Release tag must match the application's X.Y.Z version." >&2
    exit 1
fi
if [[ "$ARCH" != "arm64" && "$ARCH" != "x86_64" ]]; then
    echo "Unsupported architecture: $ARCH" >&2
    exit 1
fi

plutil -lint "$APP/Contents/Info.plist"
codesign --verify --strict "$APP"
lipo "$APP/Contents/MacOS/EasyMacTools" -verify_arch "$ARCH"
test -s "$APP/Contents/Resources/AppIcon.icns"

mkdir -p artifacts .build
PACKAGE_DIR="$(mktemp -d "$PWD/.build/release-package.XXXXXX")"
trap 'rm -rf "$PACKAGE_DIR"' EXIT
ASSET_NAME="EasyMacTools-${RELEASE_TAG}-${ARCH}"

# ditto preserves bundle symlinks, resource forks and executable permissions.
ditto -c -k --sequesterRsrc --keepParent "$APP" "artifacts/${ASSET_NAME}.zip"
ditto -x -k "artifacts/${ASSET_NAME}.zip" "$PACKAGE_DIR/zip-check"
codesign --verify --strict "$PACKAGE_DIR/zip-check/EasyMacTools.app"
lipo "$PACKAGE_DIR/zip-check/EasyMacTools.app/Contents/MacOS/EasyMacTools" -verify_arch "$ARCH"

mkdir -p "$PACKAGE_DIR/dmg"
ditto "$APP" "$PACKAGE_DIR/dmg/EasyMacTools.app"
ln -s /Applications "$PACKAGE_DIR/dmg/Applications"
cp LICENSE "$PACKAGE_DIR/dmg/LICENSE.txt"
cat > "$PACKAGE_DIR/dmg/安装说明 Read Me.txt" <<'TEXT'
EasyMacTools — macOS 13+

将 EasyMacTools.app 拖入 Applications（应用程序）后打开。
Drag EasyMacTools.app to Applications, then open it.

更新前先退出旧版。Quit the old app before updating.
此构建使用 ad-hoc 签名，未经 Apple 公证。
This build is ad-hoc signed and not notarized by Apple.
请核验下载来源及 SHA256SUMS.txt；如系统阻止运行，按「隐私与安全性」提示操作。
Verify the source and SHA256SUMS.txt; follow macOS Privacy & Security prompts if needed.

https://github.com/Unagi-cq/EasyMacTools
TEXT
hdiutil create -volname "EasyMacTools $VERSION" -srcfolder "$PACKAGE_DIR/dmg" \
    -ov -format UDZO "artifacts/${ASSET_NAME}.dmg"
hdiutil verify "artifacts/${ASSET_NAME}.dmg"
echo "Packaged: artifacts/${ASSET_NAME}.{zip,dmg}"
