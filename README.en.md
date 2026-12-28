<div align="center">
  <img src="Assets/AppIcon.png" width="120" alt="EasyMacTools icon" />
  <h1>EasyMacTools</h1>
  <p><strong>A lightweight, native, open-source productivity toolkit for macOS.</strong></p>
  <p><a href="https://unagi-cq.github.io/EasyMacTools/">Website</a> · <a href="https://github.com/Unagi-cq/EasyMacTools/releases/latest">Download</a> · <a href="README.md">简体中文</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="LICENSE">MIT License</a></p>
</div>

## Features

- CPU and memory monitoring with optional history charts.
- Event-driven battery charge, power source, estimated time, cycles and cached capacity diagnostics.
- Real-time upload and download rates on physical network interfaces using 64-bit byte counters.
- Display CPU, memory, battery and network together in the menu bar. Fixed-width readings keep the layout stable when values or units change. Configure modules, order, icons, fonts and refresh intervals.
- Login item integration and a standalone preferences window.
- Region screenshots with a configurable global F1 shortcut, PNG copy/save, movable pinned windows and wheel-driven scrolling capture.
- Optional Left Alt+Tab window switcher with numbered cards, a shared recent-focus order across Spaces and displays, and customizable shortcuts.

Preferences include independent toggles for the desktop cat, dashboard cat theme and switcher depth cards. Click the cat to toggle readings, drag to reposition it or right-click for options.

Built with Swift, SwiftUI and AppKit, without third-party runtime dependencies. Monitoring and preferences stay on your Mac. Window switching is disabled by default.

> [v0.5.2](https://github.com/Unagi-cq/EasyMacTools/releases/tag/v0.5.2) improves switching across Spaces and recent-window ordering, filters out Chrome’s fullscreen toolbar and makes similar project names easier to tell apart.

## Getting started

Download a DMG or ZIP from [GitHub Releases](https://github.com/Unagi-cq/EasyMacTools/releases/latest): choose `arm64` for Apple Silicon or `x86_64` for Intel. Drag the app from the DMG into Applications. Use the included `SHA256SUMS.txt` to verify downloads.

Requires macOS 13 or later. Apple Silicon and Intel packages are built and tested on their respective architectures. Building from source requires Swift 5.9 or later with Xcode or Command Line Tools.

```bash
git clone https://github.com/Unagi-cq/EasyMacTools.git
cd EasyMacTools
bash ./build.sh
open dist/EasyMacTools.app
```

Use the menu bar icon for metrics and the gear for settings. If you regularly build on the same Mac, run `bash ./Scripts/setup-local-signing.sh` once. Subsequent `bash ./build.sh` runs reuse the same certificate from your keychain. Keychain may ask you to allow `codesign` to use the key the first time. Grant permissions once when moving from an ad-hoc build, then keep using the same certificate and app path. Quit the app before replacing it. Builds without a configured identity and GitHub downloads are ad-hoc signed and not notarized.

## Window switching

Enable the optional switcher in Preferences → Window Switching. Choose a card size in Window Scope & Appearance. The cards wrap and scroll vertically if the list exceeds the screen. Grant Accessibility access for precise window activation and Screen Recording access for previews. Some macOS versions require an app restart after granting capture permission. Avoid conflicts with other shortcuts.

Only normal windows appear. Hidden toolbars, internal helpers, tiny surfaces and apps without windows are excluded. Separate windows from the same app and identifiable document windows on other Spaces are retained. Opt into minimized windows in Settings. All permission controls and explanations live in Settings; the switcher itself shows no authorization prompts.

An ad-hoc signed rebuild can require fresh permission grants. If macOS Settings lists EasyMacTools but the running app still reports no access, expand Advanced Diagnostics in Window Switching settings and locate the current app in Finder. Remove the stale entry, add and enable the current copy, then restart EasyMacTools.

- Hold Left Alt (Option) and press Tab repeatedly to cycle through windows.
- Release Left Alt to confirm.
- Card numbers show the order in which Tab selects windows. Windows share one recent-focus order across apps, Spaces and displays. Remaining windows keep their relative order while you cycle.

When a title does not fit, the switcher can shorten a shared prefix. For example, `company-platform-api` and `company-platform-web` become `…api` and `…web`. Compact mode also shows up to two lines of the selected title below the cards.

Record a custom shortcut or reset to the default in Preferences. Key labels follow the active keyboard layout. The recorder flags reserved or occupied combinations and restores your previous shortcut if you press Escape, leave Settings, or wait 15 seconds. If macOS rejects an Option-only combination, try Control+Option+Tab. Upgrades migrate the old Command+Tab default and preserve other saved combinations.

The switcher requests activation by window ID so a selection targets one window, including on another display or Space. If Accessibility access is missing or the target has closed, the switch ends and Advanced Diagnostics shows the result.

The switcher uses private SkyLight APIs, an optional AX-to-window-ID bridge, and a best-effort restoration watchdog. When macOS withholds window titles, the switcher can use SkyLight to confirm that a window belongs to a Space. macOS updates can change the behavior of these APIs. Independent WindowServer IDs keep real windows from the same application separate. A successful Accessibility enumeration is authoritative for current-Space windows; otherwise visible WindowServer records provide a fallback. Optional previews use ScreenCaptureKit only while the switcher is visible and after Screen Recording authorization. Frames stay in memory, are cleared on dismissal or disabling previews, and are never saved or uploaded; no audio is captured. Protected or minimized windows may not provide a preview. The app does not capture arbitrary keyboard input.

## Screenshots

Grant Screen Recording in Preferences → Screenshot. Press F1 (Fn/Globe+F1 if the keyboard uses media keys), or use the dashboard screenshot button. Hover to highlight the topmost window under the pointer and click to select it, or drag a custom region on any display (spanning windows are clipped to the current display), then hover over the icons beside the selection to see their names. The actions are cancel, scrolling capture, style, pin, save and copy. Right-click or press Escape during selection to cancel. Press the capture shortcut again to refocus an existing capture. Enter/Cmd+C copies, Cmd+S saves and F3 pins the current result (F3 is local to capture results). Drag a borderless pinned image to move it, scroll to zoom around the pointer, Ctrl+scroll to change opacity, or double-click/press Escape to close. Right-click to reset size and opacity, fit to the screen or close the pin. The shortcut is enabled by default, can be changed or disabled, and never changes macOS function-key settings. Accessibility is not required for screenshots.

For scrolling capture, choose a region at least 32 pixels tall, click the scrolling capture button, place the pointer inside the region, scroll slowly and pause between movements, then click Done. The app waits up to one second for the screen to settle before assembling the image. Resume scrolling from the preview to extend the result. Cancelling that extension restores the previous image. Continuous frames are matched by overlapping content with at least about 25% overlap. Both directions and revisits are supported without repeating captured rows. Failed/ambiguous matches preserve the result and show guidance; return to the last captured position and try a smaller movement. Avoid sticky bars, animations, zooming or changing windows. Captures are limited to one display per selection, preserve that display's Retina scale, and stop at 24,000 pixels tall or 40 million pixels.

Choose 美化 to style a capture or combine it with up to two pinned images. The 1080p and 4K options cap the long edge at 1,080 and 3,840 pixels respectively. 原尺寸排版 sizes the canvas from the source pixels before perspective effects. The canvas is limited to 40 million pixels and a 32,000-pixel long edge. Return to the original to save an unmodified image.

PNG encoding and file writes run in the background. In Screenshot settings, check pinned bitmap usage, bring all pins forward or confirm closing them all. Close individual pins to free space when you reach 12 images or 256 MiB of bitmaps.

ScreenCaptureKit excludes this app's own windows, captures no audio and runs only during an explicit capture. Images stay in memory unless copied to the clipboard or saved by the user. Pinned images remain until their windows close. Protected content may be unavailable.

## Development

```bash
bash ./test.sh
bash ./test.sh --hotkeys  # Optional Carbon registration and dispatch test in a desktop session
bash ./test.sh --screenshot-ui  # Optional per-display interaction test, requires Screen Recording
bash ./build.sh
```

Tests cover selection logic, window filtering, screenshot stitching and pixel alignment, live resource sampling and menu bar configuration. GitHub Actions builds both Apple Silicon and Intel targets. Composite image rendering is tested on physical Macs; hosted CI skips GPU-backed rendering because virtual Metal drivers can abort. System UI and permissions still require manual testing. See the [contribution guide](CONTRIBUTING.md) and [security policy](SECURITY.md).

## Website and releases

The static website lives in `docs/` and deploys to GitHub Pages when that directory changes on `main`. To release, update `CFBundleShortVersionString`, increment `CFBundleVersion` in `Info.plist`, move the completed Unreleased entries under the matching version in `CHANGELOG.md`, and push the commit and tag. Actions tests both native architectures, packages ZIPs and DMGs, generates checksums, and publishes after both builds pass. Manual dispatch accepts an existing tag and builds its exact commit.

Preview: `python3 -m http.server 4173 --directory docs`. Package locally after building: `bash ./Scripts/package-release.sh`. Outputs go to `artifacts/`. Automated builds are ad-hoc signed and not notarized.

## License

[MIT](LICENSE) © 2026 Unagi-cq. An independent project, not affiliated with Apple.
