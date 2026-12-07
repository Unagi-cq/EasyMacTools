#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/easymactools-module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/easymactools-module-cache"
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/SystemMonitor.swift Sources/EasyMacTools/Preferences.swift Sources/EasyMacTools/ShortcutFormat.swift Sources/EasyMacTools/SwitcherLogic.swift Sources/EasyMacTools/SwitcherPanelLayout.swift Sources/EasyMacTools/WindowIdentity.swift Tests/EasyMacToolsTests/main.swift -o .build/logic-tests
.build/logic-tests
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/WindowCatalog.swift Sources/EasyMacTools/WindowIdentity.swift Tests/WindowInventoryTests/main.swift -o .build/window-inventory-tests
.build/window-inventory-tests
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/WindowPreviewQueue.swift Tests/WindowPreviewTests/main.swift -o .build/window-preview-tests
.build/window-preview-tests
