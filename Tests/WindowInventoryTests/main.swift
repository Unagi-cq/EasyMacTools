import AppKit
import ApplicationServices

// Read-only integration check, including the real AX-denied fallback path.
// Do not log window titles or capture any pixels during this test.
let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.google.Chrome" }
let records = WindowCatalog.records()
let quick = WindowCatalog.quickTargets(apps: apps, cached: [], frontPID: nil)
let inventory = WindowCatalog.collect(apps: apps, frontPID: nil)
for app in apps {
    let expected = Set(records.filter { $0.pid == app.processIdentifier }.map(\.id))
    for targets in [quick, inventory.targets] {
        let actual = targets.filter { $0.app.processIdentifier == app.processIdentifier }
        precondition(expected.isSubset(of: Set(actual.compactMap(\.windowID))))
        precondition(Set(actual.map(\.id)).count == actual.count)
        if !expected.isEmpty { precondition(actual.allSatisfy(\.isWindow)) }
    }
    print("PASS: Chrome \(expected.count) WindowServer windows preserved in cold-start and full inventories; AX trusted=\(AXIsProcessTrusted())")
}
if apps.isEmpty { print("SKIP: no running Chrome; synthetic duplicate/overlapping-window cases run in test.sh") }
