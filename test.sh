#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/easymactools-module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/easymactools-module-cache"
# Exercise real Carbon registration only in an interactive desktop session.
if [[ "${1:-}" == "--hotkeys" ]]; then
    swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        Sources/EasyMacTools/{GlobalShortcut,ShortcutTrace,ShortcutFormat,SwitcherLogic}.swift \
        Tests/HotKeyIntegrationTests/main.swift -o .build/hotkey-integration-tests
    exec .build/hotkey-integration-tests
fi

app_sources=()
for source in Sources/EasyMacTools/*.swift; do
    [[ "$source" == */EntryPoint.swift ]] || app_sources+=("$source")
done
if [[ "${1:-}" == "--screenshot-ui" ]]; then
    swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        "${app_sources[@]}" Tests/ScreenshotInteractionTests/main.swift -o .build/screenshot-interaction-tests
    exec .build/screenshot-interaction-tests
fi

swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/SystemMonitor.swift Sources/EasyMacTools/Preferences.swift Sources/EasyMacTools/ShortcutFormat.swift Sources/EasyMacTools/SwitcherLogic.swift Sources/EasyMacTools/SwitcherPanelLayout.swift Sources/EasyMacTools/WindowIdentity.swift Tests/EasyMacToolsTests/main.swift -o .build/logic-tests
.build/logic-tests
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/WindowCatalog.swift Sources/EasyMacTools/WindowIdentity.swift Tests/WindowInventoryTests/main.swift -o .build/window-inventory-tests
.build/window-inventory-tests
swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" Sources/EasyMacTools/WindowPreviewQueue.swift Tests/WindowPreviewTests/main.swift -o .build/window-preview-tests
.build/window-preview-tests

# Exercise real stitching with deterministic image strips and exact pixel checks.
swiftc -O -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" "${app_sources[@]}" Tests/ScreenshotTests/main.swift -o .build/screenshot-tests
.build/screenshot-tests

# Link the real SwiftUI views without the application entry point. Verify
# that enabling more modules renders a wider single menu-bar template image.
swiftc -parse-as-library -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" "${app_sources[@]}" Tests/MenuLabelTests/main.swift -o .build/menu-label-tests
# Github-hosted virtual GPUs can abort in Metal before ImageRenderer returns.
# Still compile every view and test the module configuration on both architectures.
if [[ "${GITHUB_ACTIONS:-}" == "true" && "${RUNNER_ENVIRONMENT:-github-hosted}" == "github-hosted" && "${EASYMACTOOLS_RENDER_TESTS:-0}" != "1" ]]; then
    .build/menu-label-tests --configuration-only
else
    .build/menu-label-tests
fi
