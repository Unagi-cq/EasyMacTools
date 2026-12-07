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
- Display CPU, memory, battery and network modules together in the menu bar. Configure menu bar and dashboard module selection and order independently; customize icons, fonts, and refresh intervals.
- Login item integration and a standalone preferences window.
- Optional customizable window-level Left Alt+Tab switcher, with Accessibility-based window activation and application-level fallback.

Built with Swift, SwiftUI and AppKit, without third-party runtime dependencies. Monitoring and preferences stay on your Mac. Window switching is disabled by default.

> This README describes the latest source on main. See [Unreleased changes](CHANGELOG.md#unreleased); downloadable builds reflect their respective GitHub Release versions.

## Getting started

Download a DMG or ZIP from [GitHub Releases](https://github.com/Unagi-cq/EasyMacTools/releases/latest): choose `arm64` for Apple Silicon or `x86_64` for Intel. Drag the app from the DMG into Applications. Use the included `SHA256SUMS.txt` to verify downloads.

Requires macOS 13+ and Swift 5.9+ (Xcode or Command Line Tools). Apple Silicon has been locally tested; Intel requires further CI and hardware validation.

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
- The shortcut is displayed as individual keycaps. Record a custom chord or reset to the default in Preferences. The old default Command+Tab migrates to Left Alt+Tab; other saved custom chords are preserved. The default leaves the native Command+Tab switcher untouched.

The switcher uses private SkyLight APIs, an optional AX-to-window-ID bridge, and a best-effort restoration watchdog. When macOS withholds window titles, the switcher can use SkyLight to confirm that a window belongs to a Space. macOS updates can change the behavior of these APIs. Independent WindowServer IDs keep real windows from the same application separate. A successful Accessibility enumeration is authoritative for current-Space windows; otherwise visible WindowServer records provide a fallback. Optional previews use ScreenCaptureKit only while the switcher is visible and after Screen Recording authorization. Frames stay in memory, are cleared on dismissal or disabling previews, and are never saved or uploaded; no audio is captured. Protected or minimized windows may not provide a preview. The app does not capture arbitrary keyboard input.

## Development

```bash
bash ./test.sh
bash ./build.sh
```

Tests cover selection logic, window filtering, live resource sampling and menu bar configuration. GitHub Actions builds both Apple Silicon and Intel targets. Composite image rendering is tested on physical Macs; hosted CI skips GPU-backed rendering because virtual Metal drivers can abort. System UI and permissions still require manual testing. See the [contribution guide](CONTRIBUTING.md) and [security policy](SECURITY.md).

## Website and releases

The static website lives in `docs/` and deploys to GitHub Pages when that directory changes on `main`. To release, update `CFBundleShortVersionString` and increment `CFBundleVersion` in `Info.plist`, add a matching `CHANGELOG.md` entry, commit, then push a matching tag such as `v0.2.2`. Actions tests both native architectures, packages ZIPs and DMGs, generates checksums, and publishes only after all builds pass. Manual dispatch accepts an existing version tag and builds its exact commit, allowing retries without moving tags. Already published versions cannot be replaced.

Preview: `python3 -m http.server 4173 --directory docs`. Package locally after building: `bash ./Scripts/package-release.sh`. Outputs go to `artifacts/`. Automated builds are ad-hoc signed and not notarized.

## License

[MIT](LICENSE) © 2026 Unagi-cq. An independent project, not affiliated with Apple.
