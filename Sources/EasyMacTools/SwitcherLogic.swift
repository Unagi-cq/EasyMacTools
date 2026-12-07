import Foundation

struct SwitcherSelection {
    private(set) var index = 0
    private(set) var revision = 0
    // False while the index is still the automatic first pick.
    private(set) var userMoved = false

    mutating func begin(count: Int, verified: [Bool]? = nil) {
        invalidate()
        userMoved = false
        index = initialIndex(count: count, verified: verified)
    }

    mutating func invalidate() { revision += 1 }

    // Prefer a window the background inventory already vetted. A brand-new window
    // can be excluded by the live refresh, which would cancel the whole switch.
    private func initialIndex(count: Int, verified: [Bool]? = nil) -> Int {
        guard count > 1 else { return 0 }
        let fallback = 1
        guard let verified, verified.count == count else { return fallback }
        let candidates = 1..<count
        return candidates.first { verified[$0] } ?? fallback
    }

    // Keep windows in their original order as details arrive, then append new
    // windows. Cancel if the chosen window is gone to avoid committing a neighbor.
    mutating func reconcile(previous: [String], fresh: [String]) -> [String]? {
        let previousIDs = Set(previous)
        let freshIDs = Set(fresh)
        let ordered = previous.filter(freshIDs.contains) + fresh.filter { !previousIDs.contains($0) }
        guard previous.indices.contains(index) else {
            index = initialIndex(count: ordered.count)
            return ordered
        }
        guard let selectedIndex = ordered.firstIndex(of: previous[index]) else {
            // The user never chose the vanished window; pick again instead of cancelling.
            guard !userMoved else { return nil }
            index = initialIndex(count: ordered.count)
            return ordered
        }
        index = selectedIndex
        return ordered
    }

    mutating func cycle(count: Int) {
        userMoved = true
        guard count > 0 else { index = 0; return }
        index = (index + 1) % count
    }
    mutating func select(_ index: Int, count: Int) {
        userMoved = true
        if (0..<count).contains(index) { self.index = index }
    }
}

// Do not commit on a single transient false modifier-state sample.
struct ModifierReleaseGate {
    private(set) var consecutiveReleased = 0
    mutating func observe(commandDown: Bool) -> Bool {
        if commandDown { consecutiveReleased = 0; return false }
        consecutiveReleased += 1
        return consecutiveReleased >= 3
    }
}

enum ShortcutLeaseAction: Equatable {
    case keep, repair, stop
    static func decide(watchdogAlive: Bool, nativeEnabled: Bool) -> Self {
        guard watchdogAlive else { return .stop }
        return nativeEnabled ? .repair : .keep
    }
}

// Accessibility authorizes window enumeration/focus, not Carbon's global
// keyboard shortcuts or ordinary application activation. Model these separately.
struct SwitcherAccessPolicy {
    enum RegistrationAction: Equatable { case start, maintain, stop, idle }
    let enabled: Bool
    let registered: Bool
    let accessibilityTrusted: Bool

    var registrationAction: RegistrationAction {
        if enabled { return registered ? .maintain : .start }
        return registered ? .stop : .idle
    }

    var acceptsShortcut: Bool { enabled && registered }
    // Actual window API results decide which windows can be listed or focused.
    var shouldShowAccessibilityHelp: Bool { enabled && !accessibilityTrusted }
}
