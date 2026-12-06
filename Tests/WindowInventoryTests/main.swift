import AppKit
import ApplicationServices

// Read-only integration check, including the real AX-denied fallback path.
// Do not log window titles or capture any pixels during this test.
let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.google.Chrome" }
let records = WindowCatalog.records()
let inventory = WindowCatalog.collect(apps: apps, frontPID: nil)
let quick = WindowCatalog.quickTargets(apps: apps, cached: inventory.targets, frontPID: nil, excludedWindowIDs: inventory.excludedWindowIDs)
let allIDs = Set(records.map(\.id))
precondition(WindowCatalog.quickTargets(apps: apps, cached: [], frontPID: nil, excludedWindowIDs: allIDs).isEmpty)
for app in apps {
    let expected = Set(records.filter { $0.pid == app.processIdentifier && $0.isNormalCandidate && !inventory.excludedWindowIDs.contains($0.id) }.map(\.id))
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
