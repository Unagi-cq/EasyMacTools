import AppKit
import ApplicationServices

// Activation must stay window-scoped even when two windows belong to the same
// process or an AX element cannot be mapped to a WindowServer record.
precondition(WindowActivationScope.resolve(isWindow: true, trusted: true, hasRecord: true) == .windowID)
precondition(WindowActivationScope.resolve(isWindow: true, trusted: true, hasRecord: false) == .accessibilityWindow)
precondition(WindowActivationScope.resolve(isWindow: true, trusted: false, hasRecord: true) == .permissionRequired)
precondition(WindowActivationScope.resolve(isWindow: true, trusted: false, hasRecord: false) == .permissionRequired)
precondition(WindowActivationScope.resolve(isWindow: false, trusted: true, hasRecord: false) == .application)
precondition(WindowActivationScope.resolve(isWindow: false, trusted: false, hasRecord: false) == .application)
let exactRequest = WindowFocusResult(activated: true, raiseStatus: nil, focusedStatus: nil, exactWindowRequested: true)
precondition(exactRequest.message == "已请求精确窗口切换")
let deniedRequest = WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil, fallback: .accessibilityRequired)
precondition(deniedRequest.message == "精确窗口切换需要辅助功能权限")
print("PASS: window selections never fall back to whole-app activation")

// Simulate a normal window dropping out of AXWindows after leaving a Space.
// The fixture is never activated and does not require an interactive session.
let fixtureApp = NSRunningApplication.current
let fixturePID = fixtureApp.processIdentifier
let fixtureHandle = AXUIElementCreateApplication(fixturePID)
let local = SwitchTarget(id: "\(fixturePID):window:42", app: fixtureApp, title: "same", window: fixtureHandle,
                         minimized: false, bounds: nil, windowID: 42, hasWindowServerRecord: true, otherSpace: false)
var remote = local
remote.window = nil
remote.otherSpace = true
let sibling = SwitchTarget(id: "\(fixturePID):window:43", app: fixtureApp, title: "same", window: nil,
                           minimized: false, bounds: nil, windowID: 43, hasWindowServerRecord: true, otherSpace: true)
let retained = WindowCatalog.retainingSpaceWindows([remote, sibling], from: [local])
precondition(retained.count == 2 && retained[0].window == fixtureHandle && retained[1].window == nil)
precondition(retained[0].otherSpace == true)
remote.otherSpace = false
precondition(WindowCatalog.retainingSpaceWindows([remote], from: [local])[0].window == nil)
precondition(WindowCatalog.retainingSpaceWindows([], from: [local]).isEmpty)
let timedOut = WindowFocusResult(activated: false, raiseStatus: nil, focusedStatus: nil, reachedTargetSpace: false,
                                 exactWindowRequested: true, initialRaise: 0, spaceWindowSource: "cached")
precondition(timedOut.message == "未能切换到目标窗口所在的桌面")
precondition(timedOut.trace.contains("initialRaise=0") && timedOut.trace.contains("targetSpaceReached=false"))
print("PASS: cross-Space AX handle retention, sibling isolation, removal and timeout diagnostics")

// Read-only integration check, including the real AX-denied fallback path.
// Do not log window titles or capture any pixels during this test.
let running = NSWorkspace.shared.runningApplications
let apps = running.filter { $0.bundleIdentifier == "com.google.Chrome" }
let records = WindowCatalog.records()
let inventory = WindowCatalog.collect(apps: apps, frontPID: nil)
let quick = WindowCatalog.quickTargets(apps: apps, cached: inventory.targets, frontPID: nil,
                                       excludedWindowIDs: inventory.excludedWindowIDs,
                                       minimizedWindowIDs: inventory.minimizedWindowIDs, cgFallbackPIDs: inventory.cgFallbackPIDs)
let allIDs = Set(records.map(\.id))
precondition(WindowCatalog.quickTargets(apps: apps, cached: [], frontPID: nil, excludedWindowIDs: allIDs).isEmpty)
for app in apps {
    let expected = Set(records.filter { $0.pid == app.processIdentifier && $0.allowsUnmatched(axEnumerationComplete: !inventory.cgFallbackPIDs.contains(app.processIdentifier)) && !inventory.excludedWindowIDs.contains($0.id) }.map(\.id))
    for targets in [quick, inventory.targets] {
        let actual = targets.filter { $0.app.processIdentifier == app.processIdentifier }
        precondition(expected.isSubset(of: Set(actual.compactMap(\.windowID))))
        precondition(actual.filter { $0.window == nil }.allSatisfy { $0.windowID.map(expected.contains) == true })
        precondition(Set(actual.map(\.id)).count == actual.count)
        if !expected.isEmpty { precondition(actual.allSatisfy(\.isWindow)) }
    }
    print("PASS: Chrome \(expected.count) normal windows preserved; hidden helpers and app-only rows excluded; AX trusted=\(AXIsProcessTrusted())")
}
if apps.isEmpty { print("SKIP: no running Chrome; synthetic duplicate/overlapping-window cases run in test.sh") }

let regular = running.filter { $0.activationPolicy == .regular && !$0.isTerminated
    && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
if let app = regular.first {
    // Use an unreachable synthetic ID. No real window is focused or moved.
    let pid = app.processIdentifier
    let id = CGWindowID.max
    let window = AXUIElementCreateApplication(pid)
    let axOnly = SwitchTarget(id: "\(pid):window:\(id)", app: app, title: "AX-only fixture",
                              window: window, minimized: true, bounds: nil, windowID: id)
    let withoutID = SwitchTarget(id: "\(pid):ax:fixture", app: app, title: "No CG ID fixture",
                                  window: window, minimized: false, bounds: nil)
    func fixtureTargets(includeMinimized: Bool, fresh: Bool) -> Set<String> {
        let fixtureIDs = Set([axOnly.id, withoutID.id])
        let targets = WindowCatalog.quickTargets(apps: [app], cached: [axOnly, withoutID], frontPID: nil,
                                                 includeMinimized: includeMinimized, includeAXOnly: fresh)
        return Set(targets.map(\.id)).intersection(fixtureIDs)
    }
    precondition(fixtureTargets(includeMinimized: true, fresh: false).isEmpty)
    precondition(fixtureTargets(includeMinimized: false, fresh: true) == [withoutID.id])
    precondition(fixtureTargets(includeMinimized: true, fresh: true) == [axOnly.id, withoutID.id])
    var closed = axOnly
    closed.hasWindowServerRecord = true
    let afterClose = WindowCatalog.quickTargets(apps: [app], cached: [closed], frontPID: nil,
                                                 includeMinimized: true, includeAXOnly: true)
    precondition(!afterClose.contains { $0.id == closed.id })
    let focus = WindowCatalog.focus(SwitchTarget(id: closed.id, app: app, title: closed.title,
                                                  window: nil, minimized: false, bounds: nil, windowID: id,
                                                  hasWindowServerRecord: true))
    precondition(!focus.activated && focus.raiseStatus == nil && focus.focusedStatus == nil)
    let canceled = WindowCatalog.focus(axOnly, shouldContinue: { false })
    precondition(!canceled.activated && canceled.raiseStatus == nil && canceled.focusedStatus == nil)
    print("PASS: fresh AX-only windows honor the minimized setting, and a closed CG window does not activate its app")
}

let appsByPID = Dictionary(regular.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
if let offscreen = records.first(where: { !$0.onScreen && $0.otherSpace == true && $0.isNormalCandidate && appsByPID[$0.pid] != nil }),
   let owner = appsByPID[offscreen.pid] {
    let target = SwitchTarget(id: offscreen.identity, app: owner, title: offscreen.title, window: nil,
                              minimized: false, bounds: offscreen.bounds, windowID: offscreen.id,
                              hasWindowServerRecord: true, otherSpace: true)
    precondition(WindowCatalog.activationRecord(for: target)?.identity == offscreen.identity)
    if let otherApp = regular.first(where: { $0.processIdentifier != offscreen.pid }) {
        let wrongOwner = SwitchTarget(id: target.id, app: otherApp, title: target.title, window: nil,
                                      minimized: false, bounds: target.bounds, windowID: target.windowID,
                                      hasWindowServerRecord: true, otherSpace: true)
        precondition(WindowCatalog.activationRecord(for: wrongOwner) == nil)
    }
    print("PASS: cross-Space window ID is resolved without AX and checked against its owner")
}
if let live = records.first(where: { $0.onScreen && $0.isNormalCandidate && appsByPID[$0.pid] != nil }),
   let app = appsByPID[live.pid] {
    let unchanged = WindowCatalog.quickTargets(apps: [app], cached: [], frontPID: live.pid,
                                               excludedWindowIDs: [live.id])
    precondition(!unchanged.contains { $0.windowID == live.id })
    let restored = WindowCatalog.quickTargets(apps: [app], cached: [], frontPID: live.pid,
                                              excludedWindowIDs: [live.id], minimizedWindowIDs: [live.id])
    precondition(restored.contains { $0.windowID == live.id && !$0.minimized })
    print("PASS: a restored onscreen window supersedes a stale minimized exclusion")
}
