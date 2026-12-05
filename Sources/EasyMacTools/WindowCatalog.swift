import AppKit
import ApplicationServices

struct SwitchTarget: Identifiable {
    let id: String
    let app: NSRunningApplication
    let title: String
    let window: AXUIElement?
    let minimized: Bool
    let bounds: CGRect?

    var appName: String { app.localizedName ?? "未知应用" }
}

struct WindowInventory {
    let targets: [SwitchTarget]
    let windowCount: Int
    let appFallbackCount: Int
    let statusSummary: String
}

struct WindowFocusResult {
    let activated: Bool
    let raiseStatus: Int32?
    let focusedStatus: Int32?

    var message: String {
        if raiseStatus == 0 || focusedStatus == 0 { return "已请求精确窗口切换" }
        if activated { return "已切换应用（窗口级操作不可用时回退）" }
        return "目标应用已退出或无法激活"
    }
    var trace: String {
        "appActivated=\(activated), AXRaise=\(raiseStatus.map(String.init) ?? "n/a"), AXFocus=\(focusedStatus.map(String.init) ?? "n/a")"
    }
}

enum WindowCatalog {
    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
    private static func bounds(_ element: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(element, kAXPositionAttribute),
              let size: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point),
              AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    static func collect(apps: [NSRunningApplication], frontPID: pid_t?) -> WindowInventory {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let ordered = visible.compactMap { info -> (pid_t, CGRect)? in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let data = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary) else { return nil }
            return (pid, rect)
        }
        let apps = apps.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != ownPID }
        var result: [(SwitchTarget, Int)] = []
        var statuses: [Int32: Int] = [:]
        for (appIndex, app) in apps.enumerated() {
            let pid = app.processIdentifier
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.15)
            // AX itself is the authorization boundary. Never infer access from
            // the frontmost application's identity; use the actual query result.
            var windowValue: CFTypeRef?
            let queryStatus = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windowValue)
            statuses[queryStatus.rawValue, default: 0] += 1
            let windows = queryStatus == .success ? windowValue as? [AXUIElement] : nil
            let focused: AXUIElement? = windows != nil ? attribute(element, kAXFocusedWindowAttribute) : nil
            if let windows {
                for (index, window) in windows.enumerated() {
                    let role: String? = attribute(window, kAXRoleAttribute)
                    let subrole: String? = attribute(window, kAXSubroleAttribute)
                    guard role == kAXWindowRole, subrole != kAXSystemDialogSubrole else { continue }
                    let title: String = attribute(window, kAXTitleAttribute) ?? ""
                    let minimized: Bool = attribute(window, kAXMinimizedAttribute) ?? false
                    let rect = bounds(window)
                    let rank = ordered.firstIndex { entry in
                        guard entry.0 == pid, let rect else { return false }
                        return abs(entry.1.minX - rect.minX) < 4 && abs(entry.1.minY - rect.minY) < 4
                            && abs(entry.1.width - rect.width) < 8 && abs(entry.1.height - rect.height) < 8
                    }
                    let isFront = pid == frontPID && focused.map { CFEqual($0, window) } == true
                    let target = SwitchTarget(id: "\(pid):\(index)", app: app,
                        title: title.isEmpty ? (app.localizedName ?? "无标题窗口") : title,
                        window: window, minimized: minimized, bounds: rect)
                    result.append((target, isFront ? -1 : (rank ?? 10000 + appIndex * 100 + index)))
                }
            } else {
                // Some apps do not expose AX windows. Keep an app-level fallback, not a fake window.
                result.append((SwitchTarget(id: "\(pid):app", app: app,
                    title: app.localizedName ?? "未知应用", window: nil,
                    minimized: false, bounds: nil), pid == frontPID ? -1 : 20000 + appIndex))
            }
        }
        let targets = result.sorted { $0.1 < $1.1 }.map(\.0)
        let count = targets.filter { $0.window != nil }.count
        let summary = statuses.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        return WindowInventory(targets: targets, windowCount: count,
                               appFallbackCount: targets.count - count, statusSummary: summary)
    }

    static func focus(_ target: SwitchTarget) -> WindowFocusResult {
        guard !target.app.isTerminated else {
            return WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil)
        }
        target.app.unhide()
        if let window = target.window, target.minimized {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        let activated = target.app.activate(options: [.activateIgnoringOtherApps])
        if let window = target.window {
            let raise = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            let focus = AXUIElementSetAttributeValue(AXUIElementCreateApplication(target.app.processIdentifier),
                                                    kAXFocusedWindowAttribute as CFString, window)
            return WindowFocusResult(activated: activated, raiseStatus: raise.rawValue, focusedStatus: focus.rawValue)
        }
        return WindowFocusResult(activated: activated, raiseStatus: nil, focusedStatus: nil)
    }
}
