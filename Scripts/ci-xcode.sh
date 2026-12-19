#!/usr/bin/env bash
set -euo pipefail

# The default macOS 15 toolchain can silently compile out Liquid Glass.
DEVELOPER_DIR=$(python3 - <<'PY'
from pathlib import Path
import re

installed = {}
for app in Path("/Applications").glob("Xcode_26*.app"):
    match = re.fullmatch(r"Xcode_(26(?:\.\d+)*)\.app", app.name)
    if match:
        installed[tuple(map(int, match[1].split(".")))] = app
if not installed:
    raise SystemExit("Xcode 26 is required for Liquid Glass builds.")
print(installed[max(installed)] / "Contents/Developer")
PY
)
export DEVELOPER_DIR
xcodebuild -version
sdk=$(xcrun --sdk macosx --show-sdk-version)
echo "macOS SDK $sdk"
test "${sdk%%.*}" -ge 26
echo "DEVELOPER_DIR=$DEVELOPER_DIR" >> "$GITHUB_ENV"
