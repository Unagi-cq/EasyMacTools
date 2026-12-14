# Security policy / 安全策略

EasyMacTools is in early development. The latest published version receives security fixes on a best-effort basis.

## Reporting

Use GitHub's Security → Report a vulnerability feature if private vulnerability reporting is enabled. Otherwise, open an issue requesting a private reporting channel without disclosing the vulnerability details or sensitive information.

## Design and limitations

- Monitoring and preferences stay on the Mac; no server or telemetry is used.
- Window switching is optional and disabled by default. Accessibility access is used for window enumeration and activation, not for basic monitoring.
- Optional previews require Screen Recording permission. ScreenCaptureKit reads individual window frames only while the switcher is visible, with no audio. Images stay in memory and are discarded on dismissal, disabling previews, or revoking capture permission. Nothing is saved or uploaded.
- Screenshots require Screen Recording and run only on explicit user action, with no audio. The configured capture region stays within one display; this app’s own windows are excluded. Images stay in memory unless the user copies PNG to the system clipboard or saves a file. Pinned images remain until closed or the app exits. Scrolling capture observes wheel events only during the active session, and records no input history.
- The shortcut handler registers only its own shortcuts. Local logs record lifecycle information and return codes, not arbitrary keystrokes or window titles.
- Only when explicitly configured to use Cmd+Tab does the experimental switcher temporarily release the native shortcut using a private macOS API, with an optional private AX-to-window-ID bridge and a best-effort restoration watchdog. Restoration is not guaranteed if the OS changes or both processes terminate abnormally.
- Default builds are ad-hoc signed and not notarized. Do not disable Gatekeeper or other global protections.

If window switching behaves unexpectedly, disable the switcher and restart the app. Report the problem without exposing private information.
