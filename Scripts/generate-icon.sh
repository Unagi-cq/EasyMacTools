#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Assets .build/AppIcon.iconset .build/easymactools-module-cache
swift -module-cache-path .build/easymactools-module-cache Scripts/GenerateIcon.swift Assets/AppIcon.png
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out ".build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size*2))
    sips -z "$retina" "$retina" Assets/AppIcon.png --out ".build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
# PNG-based ICNS chunks (standard macOS Retina icon formats).
python3 - <<'PYICON'
from pathlib import Path
import struct
iconset = Path(".build/AppIcon.iconset")
types = {
    "icp4": "icon_16x16.png", "icp5": "icon_32x32.png", "icp6": "icon_32x32@2x.png",
    "ic07": "icon_128x128.png", "ic08": "icon_256x256.png",
    "ic09": "icon_512x512.png", "ic10": "icon_512x512@2x.png",
    "ic11": "icon_16x16@2x.png", "ic12": "icon_32x32@2x.png",
    "ic13": "icon_128x128@2x.png", "ic14": "icon_256x256@2x.png"
}
chunks = []
for kind, filename in types.items():
    png = (iconset / filename).read_bytes()
    chunks.append(struct.pack(">4sI", kind.encode(), len(png) + 8) + png)
data = b"".join(chunks)
Path("Assets/AppIcon.icns").write_bytes(struct.pack(">4sI", b"icns", len(data) + 8) + data)
PYICON
