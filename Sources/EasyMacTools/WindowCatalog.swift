import AppKit
import ApplicationServices
import Darwin

struct SwitchTarget: Identifiable {
    let id: String
    let app: NSRunningApplication
    let title: String
    var window: AXUIElement?
    let minimized: Bool
    let bounds: CGRect?
    var windowID: CGWindowID? = nil
    var hasWindowServerRecord = false
    var otherSpace: Bool? = nil
    var appName: String { app.localizedName ?? "未知应用" }
    var isWindow: Bool { window != nil || windowID != nil }
}

struct WindowInventory {
    let targets: [SwitchTarget]
    let windowCount: Int
    let appFallbackCount: Int
    let statusSummary: String
    var orderedOutCount: Int = 0
    var excludedWindowIDs: Set<CGWindowID> = []
    var minimizedWindowIDs: Set<CGWindowID> = []
    // Only these apps need CG-only fallback for current-Space windows.
    var cgFallbackPIDs: Set<pid_t> = []
}

struct WindowFocusResult {
    enum Fallback: String {
        case accessibilityRequired, windowUnavailable
    }

    let activated: Bool
    let raiseStatus: Int32?
    let focusedStatus: Int32?
    var fallback: Fallback = .windowUnavailable
    var reachedTargetSpace: Bool? = nil
    var exactWindowRequested = false
    var initialRaise: Int32?
    var spaceWindowSource: String?
    var message: String {
        if reachedTargetSpace == false { return "未能切换到目标窗口所在的桌面" }
        if exactWindowRequested || raiseStatus == 0 || focusedStatus == 0 { return "已请求精确窗口切换" }
        if reachedTargetSpace == true { return "已切换到目标桌面" }
        if activated {
            return fallback == .accessibilityRequired ? "已切换应用。精确窗口定位需要辅助功能权限"
                : "已切换应用。未能定位选中的窗口"
        }
        if fallback == .accessibilityRequired { return "精确窗口切换需要辅助功能权限" }
        return "目标窗口当前不可用"
    }
    var trace: String {
        let resolved = exactWindowRequested || raiseStatus == 0 || focusedStatus == 0
        let spaceInfo = spaceWindowSource.map { ", spaceWindow=\($0), initialRaise=\(initialRaise.map(String.init) ?? "n/a")" } ?? ""
        return "appActivated=\(activated), exactWindowRequested=\(exactWindowRequested), AXRaise=\(raiseStatus.map(String.init) ?? "n/a"), AXFocus=\(focusedStatus.map(String.init) ?? "n/a"), targetSpaceReached=\(reachedTargetSpace.map(String.init) ?? "n/a"), fallback=\(resolved ? "n/a" : fallback.rawValue)\(spaceInfo)"
    }
}

// A concrete window selection must never fall back to activating its whole
// app: on multiple displays that can raise unrelated sibling windows.
enum WindowActivationScope: Equatable {
    case application, windowID, accessibilityWindow, permissionRequired

    static func resolve(isWindow: Bool, trusted: Bool, hasRecord: Bool) -> Self {
        guard isWindow else { return .application }
        guard trusted else { return .permissionRequired }
        return hasRecord ? .windowID : .accessibilityWindow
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
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let spaceAPI: (connection: MainConnection, copySpaces: CopySpacesForWindows)? = {
        let processSymbols = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(processSymbols, "SLSMainConnectionID"),
              let copySpaces = dlsym(processSymbols, "SLSCopySpacesForWindows") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copySpaces, to: CopySpacesForWindows.self))
    }()

    private typealias WindowIsOrderedIn = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<UInt8>) -> Int32
    private static let windowIsOrderedIn: WindowIsOrderedIn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SLSWindowIsOrderedIn") else { return nil }
        return unsafeBitCast(symbol, to: WindowIsOrderedIn.self)
    }()

    private static func orderedIn(_ id: CGWindowID, connection: Int32) -> Bool? {
        guard let windowIsOrderedIn, connection != 0 else { return nil }
        var value: UInt8 = 0
        guard windowIsOrderedIn(connection, id, &value) == 0 else { return nil }
        return value != 0
    }

    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFrontWindow = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> Int32
    private static let windowActivationAPI: (getProcess: GetProcess, setFront: SetFrontWindow)? = {
        let processSymbols = UnsafeMutableRawPointer(bitPattern: -2)
        guard let getProcess = dlsym(processSymbols, "GetProcessForPID"),
              let setFront = dlsym(processSymbols, "_SLPSSetFrontProcessWithOptions") else { return nil }
        return (unsafeBitCast(getProcess, to: GetProcess.self), unsafeBitCast(setFront, to: SetFrontWindow.self))
    }()

    private static let copyManagedDisplaySpaces: CopyManagedDisplaySpaces? = {
        let processSymbols = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(processSymbols, "SLSCopyManagedDisplaySpaces") else { return nil }
        return unsafeBitCast(symbol, to: CopyManagedDisplaySpaces.self)
    }()

    private static func spaces(for id: CGWindowID, connection: Int32) -> [UInt64] {
        guard let spaceAPI, connection != 0 else { return [] }
        let allSpaces: Int32 = 0x7
        let memberships = spaceAPI.copySpaces(connection, allSpaces, [id] as CFArray)?.takeRetainedValue()
        return memberships as? [UInt64] ?? []
    }

    private static func spaceSnapshot(connection: Int32) -> (active: Set<UInt64>, owners: [UInt64: CGWindowID])? {
        guard connection != 0, let copyManagedDisplaySpaces,
              let displays = copyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]],
              !displays.isEmpty else { return nil }
        var spaces: Set<UInt64> = []
        var owners: [UInt64: CGWindowID] = [:]
        for display in displays {
            guard let current = display["Current Space"] as? [String: Any],
                  let id = (current["ManagedSpaceID"] as? UInt64) ?? (current["id64"] as? UInt64),
                  id != 0 else { return nil }
            spaces.insert(id)
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let owner = space["fs_wid"] as? CGWindowID, owner != 0,
                      let spaceID = (space["ManagedSpaceID"] ?? space["id64"]) as? UInt64 else { continue }
                owners[spaceID] = owner
            }
        }
        return (spaces, owners)
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
    private static func attributeStatus<T>(_ element: AXUIElement, _ name: String) -> (T?, AXError) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (status == .success ? value as? T : nil, status)
    }
    // Setting the timeout on the system-wide element changes the default for every
    // element this process creates, including window elements from AXWindows.
    private static let messagingTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.4)
    }()
    private static func bounds(_ element: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(element, kAXPositionAttribute),
              let size: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    static func records(appPIDs: Set<pid_t>? = nil, skipSpaceLookup: Set<CGWindowID> = [],
                        checkSpaces: Bool = true, recheckSpaces: Set<CGWindowID> = []) -> [WindowRecord] {
        if appPIDs?.isEmpty == true { return [] }
        let infos = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var connection: Int32?
        var snapshot: (active: Set<UInt64>, owners: [UInt64: CGWindowID])?
        var ownerByWindow: [CGWindowID: CGWindowID] = [:]
        var readActiveSpaces = false
        var rows: [WindowRecord] = infos.enumerated().compactMap { rank, info in
            guard let id = info[kCGWindowNumber as String] as? UInt32, id != 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  appPIDs?.contains(pid) ?? true,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let data = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: data as CFDictionary), rect.width >= 40, rect.height >= 40,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            let title = (info[kCGWindowName as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var record = WindowRecord(id: id, pid: pid, title: title, bounds: rect,
                onScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false, rank: rank)
            if checkSpaces || recheckSpaces.contains(id), !record.onScreen, !skipSpaceLookup.contains(id),
               record.needsSpaceLookup || !record.title.isEmpty {
                if connection == nil { connection = spaceAPI?.connection() ?? 0 }
                let connection = connection ?? 0
                let memberships = spaces(for: id, connection: connection)
                if !memberships.isEmpty && !readActiveSpaces {
                    snapshot = spaceSnapshot(connection: connection)
                    readActiveSpaces = true
                }
                record.updateSpaces(memberships, current: snapshot?.active)
                if memberships.count == 1, let owner = snapshot?.owners[memberships[0]], owner != id {
                    ownerByWindow[id] = owner
                }
                if record.otherSpace == true {
                    record.orderedIn = orderedIn(id, connection: connection)
                }
            }
            return record
        }
        if !ownerByWindow.isEmpty {
            let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for index in rows.indices {
                guard let ownerID = ownerByWindow[rows[index].id], let owner = byID[ownerID] else { continue }
                rows[index].isFullscreenToolbar = rows[index].isTopStrip(of: owner)
            }
        }
        return rows
    }
    private static func regularApps(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        apps.filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }
    private static func target(_ record: WindowRecord, app: NSRunningApplication, cached: SwitchTarget? = nil) -> SwitchTarget {
        SwitchTarget(id: record.identity, app: app,
            title: !record.title.isEmpty ? record.title : (cached?.title ?? "\(app.localizedName ?? "应用") · 窗口"),
            window: cached?.window, minimized: !record.onScreen && (cached?.minimized ?? false),
            bounds: record.bounds, windowID: record.id, hasWindowServerRecord: true,
            otherSpace: record.onScreen ? false : (record.otherSpace ?? cached?.otherSpace))
    }

    // First keypress uses the same visible-window policy as the AX inventory.
    // Never substitute an app with no eligible windows as an extra fake row.
    static func quickTargets(apps: [NSRunningApplication], cached: [SwitchTarget], frontPID: pid_t?,
                             includeMinimized: Bool = false, excludedWindowIDs: Set<CGWindowID> = [],
                             minimizedWindowIDs: Set<CGWindowID> = [], includeAXOnly: Bool = false,
                             checkSpaces: Bool = true, cgFallbackPIDs: Set<pid_t>? = nil) -> [SwitchTarget] {
        let apps = regularApps(apps)
        // Recheck only previously local windows that have gone offscreen.
        // A stale "local" flag must not drop the desktop we just left.
        let recheck = checkSpaces ? [] : Set(cached.compactMap { $0.otherSpace == false ? $0.windowID : nil })
        let records = records(appPIDs: Set(apps.map(\.processIdentifier)),
                              skipSpaceLookup: excludedWindowIDs, checkSpaces: checkSpaces, recheckSpaces: recheck)
        let recordsByPID = Dictionary(grouping: records, by: \.pid)
        let cacheByPID = Dictionary(grouping: cached, by: { $0.app.processIdentifier })
        var result: [(target: SwitchTarget, rank: Int)] = []
        for app in apps {
            let pid = app.processIdentifier
            let appRecords = recordsByPID[pid] ?? []
            let prior = cacheByPID[pid] ?? []
            let cachedByID = Dictionary(prior.compactMap { target in target.windowID.map { ($0, target) } },
                                        uniquingKeysWith: { first, _ in first })
            var addedIDs: Set<String> = []
            for var record in appRecords {
                let previous = cachedByID[record.id]
                let knownMinimized = minimizedWindowIDs.contains(record.id)
                if excludedWindowIDs.contains(record.id), !knownMinimized || !record.onScreen { continue }
                let wasMinimized = knownMinimized || previous?.minimized == true
                if !includeMinimized, wasMinimized, !record.onScreen { continue }
                // Reuse already confirmed cross-Space membership for the fast
                // keydown scan, but never infer it from an empty window title.
                if !checkSpaces, !record.onScreen, previous?.otherSpace == true {
                    record.markCachedOtherSpace()
                    // The Space may be unchanged while a window has been closed.
                    record.orderedIn = orderedIn(record.id, connection: spaceAPI?.connection() ?? 0)
                }
                let axComplete = cgFallbackPIDs.map { !$0.contains(pid) } ?? false
                guard record.includeInSnapshot(axComplete: axComplete, cachedAX: previous?.window != nil,
                                               wasOnOtherSpace: previous?.otherSpace == true,
                                               minimized: wasMinimized, hidden: app.isHidden),
                      addedIDs.insert(record.identity).inserted else { continue }
                let item = target(record, app: app, cached: previous)
                result.append((item, record.rank + (record.onScreen ? 0 : 10000)))
            }
            if includeAXOnly {
                // Only a just-completed AX read can corroborate a row that has
                // no current CG record. Never show orphaned cache on keydown.
                for target in prior where target.window != nil && !target.hasWindowServerRecord && (!target.minimized || includeMinimized) {
                    if let id = target.windowID, excludedWindowIDs.contains(id) { continue }
                    if addedIDs.insert(target.id).inserted { result.append((target, 20000)) }
                }
            }
        }
        var targets = result.sorted { $0.rank < $1.rank }.map(\.target)
        if let index = targets.firstIndex(where: { $0.app.processIdentifier == frontPID }) {
            targets.insert(targets.remove(at: index), at: 0)
        }
        return targets
    }

    static func collect(apps: [NSRunningApplication], frontPID: pid_t?, includeMinimized: Bool = false) -> WindowInventory {
        _ = messagingTimeout
        let apps = regularApps(apps)
        let recordsByPID = Dictionary(grouping: records(appPIDs: Set(apps.map(\.processIdentifier))), by: \.pid)
        var result: [(SwitchTarget, Int)] = []
        var statuses: [Int32: Int] = [:]
        var orderedOutCount = 0
        var excluded: Set<CGWindowID> = []
        var minimizedWindowIDs: Set<CGWindowID> = []
        var cgFallbackPIDs: Set<pid_t> = []
        let trusted = AXIsProcessTrusted()
        for (appIndex, app) in apps.enumerated() {
            let pid = app.processIdentifier
            let appRecords = recordsByPID[pid] ?? []
            orderedOutCount += appRecords.filter { $0.orderedIn == false }.count
            let candidates = appRecords.filter(\.isNormalCandidate)
            let (windows, focused, status) = trusted ? accessibleWindows(pid: pid, readFocused: pid == frontPID)
                : ([], nil, AXError.apiDisabled)
            statuses[status.rawValue, default: 0] += 1
            let recordsByID = windows.isEmpty ? [:] : Dictionary(appRecords.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var axComplete = status == .success
            var used: Set<UInt32> = []
            var seenAX: Set<AXUIElement> = []
            for (index, window) in windows.enumerated() {
                guard seenAX.insert(window).inserted else { continue }
                let (role, roleStatus): (String?, AXError) = attributeStatus(window, kAXRoleAttribute)
                // A timeout means the app stopped answering mid-scan. Its remaining windows
                // would each cost another timeout, so keep the WindowServer rows instead.
                if roleStatus == .cannotComplete {
                    statuses[roleStatus.rawValue, default: 0] += 1
                    axComplete = false
                    break
                }
                guard role == kAXWindowRole else {
                    if let id = identifier(window) { used.insert(id); excluded.insert(id) }
                    continue
                }
                let subrole: String? = attribute(window, kAXSubroleAttribute)
                let title: String = attribute(window, kAXTitleAttribute) ?? ""
                let minimized: Bool = attribute(window, kAXMinimizedAttribute) ?? false
                let rect = bounds(window)
                let exactID = identifier(window)
                if let exactID, used.contains(exactID) { continue }
                let record: WindowRecord?
                if let exactID {
                    record = recordsByID[exactID]
                } else {
                    record = WindowMatching.match(id: nil, title: title, bounds: rect, records: candidates, used: used)
                }
                let id = record?.id ?? exactID
                let normalCGWindow = record?.isNormalCandidate == true
                let documentSized = rect.map { $0.width >= 120 && $0.height >= 80 } ?? minimized
                let closeButton: AXUIElement? = (!normalCGWindow || subrole == nil) && documentSized
                    ? attribute(window, kAXCloseButtonAttribute) : nil
                let normal = subrole == kAXStandardWindowSubrole || (subrole == nil && closeButton != nil)
                // AX can also expose hidden helper windows. A standard window
                // must be visible, on another Space, minimized, app-hidden, or
                // genuinely AX-only with a close button.
                let defensible = normalCGWindow || (closeButton != nil && (minimized || app.isHidden || record == nil))
                guard record?.isFullscreenToolbar != true, normal, documentSized || normalCGWindow, defensible else {
                    // Consume nonstandard AX IDs so the CG merge cannot re-add
                    // floating panels or system dialogs we just excluded.
                    if let id { used.insert(id); excluded.insert(id) }
                    continue
                }
                if minimized, let id { minimizedWindowIDs.insert(id) }
                guard !minimized || includeMinimized else {
                    if let id { used.insert(id); excluded.insert(id) }
                    continue
                }
                // Without an exact ID, keep a confirmed AX window under its
                // own identity rather than guessing between overlapping CG
                // surfaces. The authoritative merge below will not duplicate it.
                if let id { guard used.insert(id).inserted else { continue } }
                let target = SwitchTarget(id: id.map { "\(pid):window:\($0)" } ?? "\(pid):ax:\(CFHash(window))", app: app,
                    title: title.isEmpty ? "\(app.localizedName ?? "应用") · 窗口" : title,
                    window: window, minimized: minimized, bounds: rect ?? record?.bounds,
                    windowID: id, hasWindowServerRecord: record != nil,
                    otherSpace: record.flatMap { $0.onScreen ? false : $0.otherSpace })
                let isFront = pid == frontPID && focused.map { CFEqual($0, window) } == true
                result.append((target, isFront ? -1 : (record.map { $0.rank + ($0.onScreen ? 0 : 10000) } ?? 15000 + appIndex * 100 + index)))
            }
            // A successful AX enumeration is authoritative for the current
            // Space. Do not add unrecognized CG surfaces as phantom windows.
            // Cross-Space records can be absent from AXWindows, so retain them
            // only when their membership is independently confirmed.
            if !axComplete { cgFallbackPIDs.insert(pid) }
            for record in candidates where !used.contains(record.id) {
                guard record.allowsUnmatched(axEnumerationComplete: axComplete) else { continue }
                result.append((target(record, app: app), record.rank + (record.onScreen ? 0 : 10000)))
            }
        }
        let targets = result.sorted { $0.1 < $1.1 }.map(\.0)
        let count = targets.filter(\.isWindow).count
        let summary = statuses.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
        return WindowInventory(targets: targets, windowCount: count, appFallbackCount: targets.count - count,
                               statusSummary: summary, orderedOutCount: orderedOutCount, excludedWindowIDs: excluded, minimizedWindowIDs: minimizedWindowIDs, cgFallbackPIDs: cgFallbackPIDs)
    }

    private static func accessibleWindows(pid: pid_t, readFocused: Bool) -> ([AXUIElement], AXUIElement?, AXError) {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.4)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        let windows = status == .success ? value as? [AXUIElement] ?? [] : []
        let focused: AXUIElement? = readFocused && !windows.isEmpty ? attribute(element, kAXFocusedWindowAttribute) : nil
        return (windows, focused, status)
    }

    // Read only the foreground application's actual focused window, without
    // enumerating every application's AXWindows. Called off the main thread.
    static func focusedWindowIdentity(pid: pid_t) -> String? {
        _ = messagingTimeout
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let window: AXUIElement = attribute(app, kAXFocusedWindowAttribute) else { return nil }
        let role: String? = attribute(window, kAXRoleAttribute)
        guard role == kAXWindowRole else { return nil }
        let subrole: String? = attribute(window, kAXSubroleAttribute)
        guard subrole == nil || subrole == kAXStandardWindowSubrole else { return nil }
        if let id = identifier(window) {
            // The AX focused window can belong to the outgoing Space even
            // when the foreground PID has not changed.
            guard isOnScreen(id: id, pid: pid) else { return nil }
            return "\(pid):window:\(id)"
        }
        // Match the catalog's identity when the optional AX-to-CG bridge is
        // unavailable. Do not guess between overlapping identical windows.
        let title: String = attribute(window, kAXTitleAttribute) ?? ""
        let candidates = records(appPIDs: [pid], checkSpaces: false).filter(\.isNormalCandidate)
        if let match = WindowMatching.match(id: nil, title: title, bounds: bounds(window), records: candidates, used: []) {
            return match.identity
        }
        return "\(pid):ax:\(CFHash(window))"
    }

    static func focus(_ target: SwitchTarget, shouldContinue: () -> Bool = { true }) -> WindowFocusResult {
        _ = messagingTimeout
        let unavailable = WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil)
        guard !target.app.isTerminated, shouldContinue() else { return unavailable }
        let record = activationRecord(for: target)
        guard !target.hasWindowServerRecord || record != nil, shouldContinue() else { return unavailable }
        switch WindowActivationScope.resolve(isWindow: target.isWindow, trusted: AXIsProcessTrusted(), hasRecord: record != nil) {
        case .application:
            return WindowFocusResult(activated: activate(target.app), raiseStatus: nil, focusedStatus: nil)
        case .permissionRequired:
            return WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil,
                                     fallback: .accessibilityRequired)
        case .windowID, .accessibilityWindow:
            break
        }

        let appElement = AXUIElementCreateApplication(target.app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        if let record, !record.onScreen, (target.otherSpace == true || !target.minimized) {
            return focusOffscreen(target, record: record, in: appElement, shouldContinue: shouldContinue)
        }
        let cached = validCachedWindow(for: target)
        guard let window = cached ?? locateWindow(for: target, in: appElement, record: record) else {
            // A CG-only target still has an exact identity even if AXWindows
            // cannot resolve it. Do not substitute a different application window.
            guard let record, shouldContinue() else { return unavailable }
            if target.app.isHidden { target.app.unhide() }
            guard shouldContinue() else { return unavailable }
            let requested = requestWindowActivation(record)
            return WindowFocusResult(activated: requested, raiseStatus: nil, focusedStatus: nil,
                                     exactWindowRequested: requested)
        }

        guard shouldContinue() else { return unavailable }
        if target.app.isHidden { target.app.unhide() }
        if target.minimized || record?.onScreen != true {
            let minimized: Bool? = attribute(window, kAXMinimizedAttribute)
            if minimized == true { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        }
        guard shouldContinue() else { return unavailable }
        // Use the same window-specific activation path on the current Space
        // as on other Spaces. App activation before AXRaise can bring every
        // Chrome window forward, including those on another monitor.
        let currentRecord = record ?? identifier(window).flatMap { id in
            records(appPIDs: [target.app.processIdentifier], checkSpaces: false).first { $0.id == id }
        }
        guard shouldContinue() else { return unavailable }
        let requested = currentRecord.map(requestWindowActivation) ?? false
        guard shouldContinue() else { return unavailable }
        // If the optional WindowServer bridge is missing, use only this AX
        // window. Never fall back to app.activate() for a window selection.
        var (focused, raised) = focus(window, in: appElement)
        if cached != nil, focused != .success, raised != .success,
           focused == .invalidUIElement || raised == .invalidUIElement,
           shouldContinue(), let replacement = locateWindow(for: target, in: appElement, record: record, ignoring: window),
           shouldContinue() {
            AXUIElementSetAttributeValue(replacement, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            (focused, raised) = focus(replacement, in: appElement)
        }
        let fallback: WindowFocusResult.Fallback = focused == .apiDisabled || raised == .apiDisabled
            ? .accessibilityRequired : .windowUnavailable
        return WindowFocusResult(activated: requested || (target.app.isActive && (focused == .success || raised == .success)),
                                 raiseStatus: raised.rawValue, focusedStatus: focused.rawValue,
                                 fallback: fallback, exactWindowRequested: requested)
    }

    private static func requestWindowActivation(_ record: WindowRecord) -> Bool {
        guard let api = windowActivationAPI else { return false }
        var process = ProcessSerialNumber()
        let userGeneratedActivation: UInt32 = 0x200
        return api.getProcess(record.pid, &process) == noErr
            && api.setFront(&process, record.id, userGeneratedActivation) == 0
    }

    // AXWindows may omit windows on inactive Spaces. Retain an existing
    // handle only while both the owning process and exact CG ID still match.
    static func retainingSpaceWindows(_ fresh: [SwitchTarget], from previous: [SwitchTarget]) -> [SwitchTarget] {
        let known = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return fresh.map { target in
            guard target.otherSpace == true, target.window == nil, let id = target.windowID,
                  let old = known[target.id], old.windowID == id, old.app == target.app else { return target }
            var updated = target
            updated.window = old.window
            return updated
        }
    }

    // Optional AX bridge for a window that has never been on the active
    // desktop since launch. Only used for a user-selected, known CG window
    // after the normal AX query failed. Never choose by title or position.
    private typealias RemoteElement = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let remoteElement: RemoteElement? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementCreateWithRemoteToken")
        else { return nil }
        return unsafeBitCast(symbol, to: RemoteElement.self)
    }()

    private static func spaceWindow(_ record: WindowRecord, shouldContinue: () -> Bool) -> AXUIElement? {
        guard let remoteElement, getWindowID != nil, AXIsProcessTrusted() else { return nil }
        let deadline = ContinuousClock.now + .milliseconds(250)
        var token = Data()
        for field in [UInt32(bitPattern: record.pid), 0, 0x636f636f] {
            withUnsafeBytes(of: field.littleEndian) { token.append(contentsOf: $0) }
        }
        token.append(Data(count: 8))
        for index in UInt64(0)..<1024 {
            guard shouldContinue(), ContinuousClock.now < deadline else { break }
            withUnsafeBytes(of: index.littleEndian) { token.replaceSubrange(12..<20, with: $0) }
            guard let element = remoteElement(token as CFData)?.takeRetainedValue(),
                  identifier(element) == record.id else { continue }
            // Controls can also yield their parent window's CG ID.
            let role: String? = attribute(element, kAXRoleAttribute)
            let window: AXUIElement? = role == kAXWindowRole ? element : attribute(element, kAXWindowAttribute)
            var owner: pid_t = 0
            guard let window, AXUIElementGetPid(window, &owner) == .success, owner == record.pid,
                  identifier(window) == record.id,
                  (attribute(window, kAXRoleAttribute) as String?) == kAXWindowRole else { continue }
            return window
        }
        return nil
    }

    private static func focusOffscreen(_ target: SwitchTarget, record: WindowRecord, in app: AXUIElement,
                                       shouldContinue: () -> Bool) -> WindowFocusResult {
        let failed = WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil, reachedTargetSpace: false)
        guard shouldContinue() else { return failed }
        if target.app.isHidden { target.app.unhide() }
        if target.minimized, let window = validCachedWindow(for: target), shouldContinue() {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }

        // Activating only the app can bring up a different window of that same
        // app. Ask WindowServer to activate the exact ID, even if AXWindows
        // won't expose that window until its Space becomes active.
        guard shouldContinue() else { return failed }
        let requested = requestWindowActivation(record)
        // A successful SetFront request can leave the desktop unchanged.
        // Raise the specific window BEFORE waiting for it to become visible.
        var window = validCachedWindow(for: target)
        var source = "cached"
        if window == nil {
            source = "AX"
            window = locateWindow(for: target, in: app, record: record)
        }
        if window == nil, target.otherSpace == true, !reachedDesktop(of: record) {
            source = "remote"
            window = spaceWindow(record, shouldContinue: shouldContinue)
        }
        guard shouldContinue(), !target.app.isTerminated else { return failed }
        let initialRaise = window.map { AXUIElementPerformAction($0, kAXRaiseAction as CFString).rawValue }
        if window == nil { source = "unresolved" }
        guard requested || initialRaise == AXError.success.rawValue else {
            return WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil,
                                     reachedTargetSpace: false, initialRaise: initialRaise, spaceWindowSource: source)
        }

        // A Space transition is asynchronous. Wait off the main thread for the
        // exact window to appear before raising it. A new selection cancels this wait.
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        var reachedTargetSpace = false
        repeat {
            guard shouldContinue(), !target.app.isTerminated else { return failed }
            if reachedDesktop(of: record) {
                reachedTargetSpace = true
                let resolved = locateWindow(for: target, in: app, record: record) ?? window
                guard shouldContinue() else { return failed }
                if let resolved {
                    let (focused, raised) = focus(resolved, in: app)
                    return WindowFocusResult(activated: true, raiseStatus: raised.rawValue,
                                             focusedStatus: focused.rawValue, reachedTargetSpace: true,
                                             exactWindowRequested: requested, initialRaise: initialRaise,
                                             spaceWindowSource: source)
                }
            }
            Thread.sleep(forTimeInterval: 0.03)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return WindowFocusResult(activated: reachedTargetSpace, raiseStatus: nil, focusedStatus: nil,
                                 reachedTargetSpace: reachedTargetSpace, exactWindowRequested: requested,
                                 initialRaise: initialRaise, spaceWindowSource: source)
    }

    private static func activate(_ app: NSRunningApplication) -> Bool {
        if app.isHidden { app.unhide() }
        if #available(macOS 14.0, *) { return app.activate() }
        return app.activate(options: [.activateIgnoringOtherApps])
    }

    private static func focus(_ window: AXUIElement, in app: AXUIElement) -> (AXError, AXError) {
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let focused = AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, window)
        let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return (focused, raised)
    }

    private static func validCachedWindow(for target: SwitchTarget) -> AXUIElement? {
        guard let window = target.window else { return nil }
        if let wantedID = target.windowID, let actualID = identifier(window) {
            return actualID == wantedID ? window : nil
        }
        let role: String? = attribute(window, kAXRoleAttribute)
        return role == kAXWindowRole ? window : nil
    }

    static func activationRecord(for target: SwitchTarget) -> WindowRecord? {
        guard let id = target.windowID else { return nil }
        // The per-ID description API can return an empty array for live
        // windows. Use the all-Spaces inventory that supplied the target.
        return records(appPIDs: [target.app.processIdentifier], checkSpaces: false).first { $0.id == id }
    }

    private static func reachedDesktop(of record: WindowRecord) -> Bool {
        guard isOnScreen(id: record.id, pid: record.pid) else { return false }
        // During a slide both desktops can be rendered. Wait if membership
        // still positively identifies the destination as an inactive Space.
        guard let connection = spaceAPI?.connection(), connection != 0 else { return true }
        var destination = record
        destination.updateSpaces(spaces(for: record.id, connection: connection),
                                 current: spaceSnapshot(connection: connection)?.active)
        return destination.otherSpace != true
    }

    private static func isOnScreen(id: CGWindowID, pid: pid_t) -> Bool {
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] ?? []
        if let entry = info.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == id }) {
            return entry[kCGWindowOwnerPID as String] as? pid_t == pid
                && entry[kCGWindowIsOnscreen as String] as? Bool == true
        }
        // A per-ID query can be empty during a desktop transition.
        let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        return visible.contains {
            $0[kCGWindowNumber as String] as? CGWindowID == id && $0[kCGWindowOwnerPID as String] as? pid_t == pid
        }
    }

    private static func locateWindow(for target: SwitchTarget, in app: AXUIElement, record: WindowRecord?,
                                     ignoring stale: AXUIElement? = nil) -> AXUIElement? {
        guard let id = target.windowID else { return nil }
        if let focused: AXUIElement = attribute(app, kAXFocusedWindowAttribute), identifier(focused) == id,
           stale.map({ !CFEqual($0, focused) }) ?? true { return focused }
        let windows: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
        var unknown: Set<AXUIElement> = []
        for window in windows {
            if let stale, CFEqual(window, stale) { continue }
            if let candidateID = identifier(window) {
                if candidateID == id { return window }
            } else {
                unknown.insert(window)
            }
        }
        guard !unknown.isEmpty, let record else { return nil }
        let rect = record.bounds
        let title = record.title
        let pid = target.app.processIdentifier
        guard !records(appPIDs: [pid], checkSpaces: false).contains(where: {
            $0.id != id && WindowMatching.sameBounds(rect, $0.bounds) && WindowMatching.compatibleTitles(title, $0.title)
        }) else { return nil }
        let matching = unknown.filter { window in
            guard WindowMatching.sameBounds(rect, bounds(window)) else { return false }
            let role: String? = attribute(window, kAXRoleAttribute)
            let subrole: String? = attribute(window, kAXSubroleAttribute)
            guard role == kAXWindowRole, subrole == nil || subrole == kAXStandardWindowSubrole else { return false }
            let candidateTitle: String = attribute(window, kAXTitleAttribute) ?? ""
            return WindowMatching.compatibleTitles(title, candidateTitle)
        }
        return matching.count == 1 ? matching.first : nil
    }
}
