#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# The app has no package dependencies. Compile directly with the installed Swift toolchain.
# Keep compiler outputs inside this project.
export CLANG_MODULE_CACHE_PATH="$PWD/.build/easymactools-module-cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH" dist
ARCH="${ARCH:-$(uname -m)}"
APP="dist/EasyMacTools.app"
STAGING=$(mktemp -d "$PWD/.build/app-build.XXXXXX")
trap 'rm -rf -- "$STAGING"' EXIT
STAGED_APP="$STAGING/EasyMacTools.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"

# A local signing receipt pins the same Keychain certificate across rebuilds.
identity_file="$HOME/Library/Application Support/EasyMacTools/local-signing.sha1"
identity="${SIGN_IDENTITY:-}"
using_local_identity=false
if [[ -z "$identity" && -e "$identity_file" ]]; then
    identity=$(cat "$identity_file")
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "Invalid EasyMacTools signing identity in $identity_file" >&2
        exit 1
    fi
    using_local_identity=true
fi
identity="${identity:--}"

swiftc -O -parse-as-library -target "$ARCH-apple-macosx13.0" \
    -sdk "$(xcrun --show-sdk-path)" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Sources/EasyMacTools/*.swift -o "$STAGED_APP/Contents/MacOS/EasyMacTools" "$@"
cp Info.plist "$STAGED_APP/Contents/Info.plist"
cp Sources/EasyMacTools/Resources/CatHead.png "$STAGED_APP/Contents/Resources/"
cp Assets/AppIcon.icns "$STAGED_APP/Contents/Resources/AppIcon.icns"
if [[ "$using_local_identity" == true ]]; then
    codesign --force --sign "$identity" --timestamp=none "$STAGED_APP"
    codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$STAGED_APP"
else
    codesign --force --sign "$identity" "$STAGED_APP"
    codesign --verify --strict "$STAGED_APP"
fi
if [[ "$identity" == "-" ]]; then
    echo "Note: ad-hoc signing; macOS may require re-authorization after rebuilding."
fi

# Keep the current app intact until the replacement has passed verification.
if [[ -e "$APP" ]]; then mv "$APP" "$STAGING/previous.app"; fi
if ! mv "$STAGED_APP" "$APP"; then
    if [[ -e "$STAGING/previous.app" ]] && ! mv "$STAGING/previous.app" "$APP"; then
        trap - EXIT
        echo "The previous app is at $STAGING/previous.app" >&2
    fi
    exit 1
fi
echo "Built: $(pwd)/$APP"
