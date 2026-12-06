import AppKit
import ApplicationServices
import Darwin

struct SwitchTarget: Identifiable {
    let id: String
    let app: NSRunningApplication
    let title: String
    let window: AXUIElement?
    let minimized: Bool
    let bounds: CGRect?
    var windowID: CGWindowID? = nil
    var appName: String { app.localizedName ?? "未知应用" }
    var isWindow: Bool { window != nil || windowID != nil }
}

struct WindowInventory {
    let targets: [SwitchTarget]
    let windowCount: Int
    let appFallbackCount: Int
    let statusSummary: String
    var excludedWindowIDs: Set<CGWindowID> = []
}

struct WindowFocusResult {
    let activated: Bool
    let raiseStatus: Int32?
    let focusedStatus: Int32?
    var message: String {
        if raiseStatus == 0 || focusedStatus == 0 { return "已请求精确窗口切换" }
        if activated { return "已切换应用；精确窗口定位需要可用的辅助功能权限" }
        return "目标窗口已关闭或应用无法激活"
    }
    var trace: String {
        "appActivated=\(activated), AXRaise=\(raiseStatus.map(String.init) ?? "n/a"), AXFocus=\(focusedStatus.map(String.init) ?? "n/a")"
    }
}

enum WindowCatalog {
    // Optional private bridge for exact AX/WindowServer identity. Resolve at
    // runtime and fall back to public geometry/title matching if unavailable.
    private typealias GetWindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32
    private static let getWindowID: GetWindowID? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindowID.self)
    }()
    private static func identifier(_ window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let getWindowID, getWindowID(window, &id) == 0, id != 0 else { return nil }
        return id
    }

    // Public CG metadata omits the titles of other apps' windows when screen
    // recording is unavailable. Use read-only Space membership to corroborate
    // otherwise ambiguous records. The public CG/AX paths still work if the
    // optional bridge cannot be resolved.
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let spaceAPI: (connection: MainConnection, copySpaces: CopySpacesForWindows)? = {
        let processSymbols = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(processSymbols, "SLSMainConnectionID"),
              let copySpaces = dlsym(processSymbols, "SLSCopySpacesForWindows") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copySpaces, to: CopySpacesForWindows.self))
    }()

    private static func hasSpace(_ id: CGWindowID) -> Bool {
        guard let spaceAPI else { return false }
        let connection = spaceAPI.connection()
        guard connection != 0 else { return false }
        let allSpaces: Int32 = 0x7
        guard let spaces = spaceAPI.copySpaces(connection, allSpaces, [id] as CFArray)?.takeRetainedValue() else { return false }
        return CFArrayGetCount(spaces) > 0
    }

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
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    static func records() -> [WindowRecord] {
        let infos = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return infos.enumerated().compactMap { rank, info in
            guard let id = info[kCGWindowNumber as String] as? UInt32, id != 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let data = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary), rect.width >= 40, rect.height >= 40,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            let title = (info[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var record = WindowRecord(id: id, pid: pid, title: title, bounds: rect,
                onScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false, rank: rank)
            if record.needsSpaceLookup { record.hasSpace = hasSpace(id) }
            return record
        }
    }
    private static func regularApps(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        apps.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }
    private static func target(_ record: WindowRecord, app: NSRunningApplication, cached: SwitchTarget? = nil, number: Int) -> SwitchTarget {
        SwitchTarget(id: record.identity, app: app,
            title: !record.title.isEmpty ? record.title : (cached?.title ?? "\(app.localizedName ?? "应用") · 窗口 \(number)"),
            window: cached?.window, minimized: cached?.minimized ?? false, bounds: record.bounds, windowID: record.id)
    }

    // First keypress uses the same visible-window policy as the AX inventory.
    // Never substitute an app with no eligible windows as an extra fake row.
    static func quickTargets(apps: [NSRunningApplication], cached: [SwitchTarget], frontPID: pid_t?, includeMinimized: Bool = false, excludedWindowIDs: Set<CGWindowID> = []) -> [SwitchTarget] {
        let records = records()
        var result: [SwitchTarget] = []
        for app in regularApps(apps) {
            let current = records.filter { $0.pid == app.processIdentifier && $0.isNormalCandidate && !excludedWindowIDs.contains($0.id) }
            let prior = cached.filter { $0.app.processIdentifier == app.processIdentifier }
            for (index, record) in current.enumerated() {
                result.append(target(record, app: app, cached: prior.first { $0.windowID == record.id }, number: index + 1))
            }
            let visibleIDs = Set(current.map(\.id))
            let allIDs = Set(records.filter { $0.pid == app.processIdentifier }.map(\.id))
            let axOnly = prior.filter { target in
                guard target.window != nil, !target.minimized || includeMinimized else { return false }
                return target.windowID.map { allIDs.contains($0) && !visibleIDs.contains($0) && !excludedWindowIDs.contains($0) } ?? true
            }
            result += axOnly
        }
        let ranks = Dictionary(records.map { ($0.identity, $0.rank + ($0.onScreen ? 0 : 10000)) }, uniquingKeysWith: min)
        result.sort { (ranks[$0.id] ?? 20000) < (ranks[$1.id] ?? 20000) }
        if let index = result.firstIndex(where: { $0.app.processIdentifier == frontPID }) {
            result.insert(result.remove(at: index), at: 0)
        }
        return result
    }

    static func collect(apps: [NSRunningApplication], frontPID: pid_t?, includeMinimized: Bool = false) -> WindowInventory {
        let records = records()
        var result: [(SwitchTarget, Int)] = []
        var statuses: [Int32: Int] = [:]
        var excluded: Set<CGWindowID> = []
        for (appIndex, app) in regularApps(apps).enumerated() {
            let pid = app.processIdentifier
            let appRecords = records.filter { $0.pid == pid }
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.4)
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
            statuses[status.rawValue, default: 0] += 1
            let windows = status == .success ? value as? [AXUIElement] ?? [] : []
            let focused: AXUIElement? = windows.isEmpty ? nil : attribute(element, kAXFocusedWindowAttribute)
            var used: Set<UInt32> = []
            var seenAX: [AXUIElement] = []
            for (index, window) in windows.enumerated() {
                let role: String? = attribute(window, kAXRoleAttribute)
                let subrole: String? = attribute(window, kAXSubroleAttribute)
                guard role == kAXWindowRole,
                      !seenAX.contains(where: { CFEqual($0, window) }) else { continue }
                seenAX.append(window)
                let title: String = attribute(window, kAXTitleAttribute) ?? ""
                let minimized: Bool = attribute(window, kAXMinimizedAttribute) ?? false
                let rect = bounds(window)
                let exactID = identifier(window)
                let record = WindowMatching.match(id: exactID, title: title, bounds: rect, records: appRecords, used: used)
                let id = record?.id ?? exactID
                let normal = subrole == kAXStandardWindowSubrole || subrole == nil
                let closeButton: AXUIElement? = subrole == kAXStandardWindowSubrole ? attribute(window, kAXCloseButtonAttribute) : nil
                let verifiedDocument = subrole == kAXStandardWindowSubrole && closeButton != nil
                    && (rect.map { $0.width >= 120 && $0.height >= 80 } ?? false)
                guard normal, !minimized || includeMinimized,
                      record?.isNormalCandidate == true || verifiedDocument else {
                    // Consume nonstandard AX IDs so the CG merge cannot re-add
                    // floating panels or system dialogs we just excluded.
                    if let id { used.insert(id); excluded.insert(id) }
                    continue
                }
                if id == nil, !minimized, appRecords.contains(where: { WindowMatching.sameBounds($0.bounds, rect) }) {
                    // Ambiguous AX windows are represented by their independent
                    // WindowServer rows, rather than duplicated or guessed.
                    continue
                }
                if let id { guard used.insert(id).inserted else { continue } }
                let target = SwitchTarget(id: id.map { "\(pid):window:\($0)" } ?? "\(pid):ax:\(CFHash(window))", app: app,
                    title: title.isEmpty ? "\(app.localizedName ?? "应用") · 窗口 \(index + 1)" : title,
                    window: window, minimized: minimized, bounds: rect ?? record?.bounds, windowID: id)
                let isFront = pid == frontPID && focused.map { CFEqual($0, window) } == true
                result.append((target, isFront ? -1 : (record.map { $0.rank + ($0.onScreen ? 0 : 10000) } ?? 15000 + appIndex * 100 + index)))
            }
            // Include missing windows even if AX returned a partial success.
            let candidates = appRecords.filter(\.isNormalCandidate)
            for (index, record) in candidates.enumerated() where !used.contains(record.id) {
                result.append((target(record, app: app, number: index + 1), record.rank + (record.onScreen ? 0 : 10000)))
            }
        }
        let targets = result.sorted { $0.1 < $1.1 }.map(\.0)
        let count = targets.filter(\.isWindow).count
        let summary = statuses.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        return WindowInventory(targets: targets, windowCount: count, appFallbackCount: targets.count - count, statusSummary: summary, excludedWindowIDs: excluded)
    }

    static func focus(_ target: SwitchTarget) -> WindowFocusResult {
        guard !target.app.isTerminated else { return WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil) }
        let appElement = AXUIElementCreateApplication(target.app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        let current: [AXUIElement] = attribute(appElement, kAXWindowsAttribute) ?? []
        var window = target.window
        if window == nil, let id = target.windowID {
            window = current.first { identifier($0) == id }
            if window == nil {
                let matches = current.filter { candidate in
                    let title: String = attribute(candidate, kAXTitleAttribute) ?? ""
                    let record = WindowRecord(id: id, pid: target.app.processIdentifier, title: target.title,
                        bounds: target.bounds ?? .zero, onScreen: true, rank: 0)
                    return WindowMatching.match(id: nil, title: title, bounds: bounds(candidate), records: [record], used: []) != nil
                }
                if matches.count == 1 { window = matches[0] }
            }
        }
        target.app.unhide()
        if let window { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        let activated = target.app.activate(options: [.activateIgnoringOtherApps])
        if let window {
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
            let focus = AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, window)
            let raise = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return WindowFocusResult(activated: activated, raiseStatus: raise.rawValue, focusedStatus: focus.rawValue)
        }
        return WindowFocusResult(activated: activated, raiseStatus: nil, focusedStatus: nil)
    }
}
