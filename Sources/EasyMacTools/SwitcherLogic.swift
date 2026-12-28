import Foundation

// Global, window-level MRU. WindowServer's stacking order is only an initial
// fallback; it can differ from keyboard focus order across displays and Spaces.
struct WindowRecency {
    private(set) var focusedIDs: [String] = []
    private var previousOrder: [String] = []
    private static let historyLimit = 512

    // Bridge the gap between releasing Alt and AX confirming the window.
    // A request alone must never permanently promote a failed switch.
    private(set) var pendingID: String?

    private var awaitingSpace = false

    mutating func expectFocus(_ id: String?, acrossSpaces: Bool = false) {
        pendingID = id
        awaitingSpace = id != nil && acrossSpaces
    }

    mutating func activationFinished(success: Bool) {
        awaitingSpace = false
        if !success { pendingID = nil }
    }

    func currentWindow(focused: String?, foreground: [String], available: Set<String>) -> String? {
        if let pendingID, available.contains(pendingID) { return pendingID }
        // AX can still report a sibling on the previous desktop.
        if let focused, foreground.contains(focused) { return focused }
        let eligible = Set(foreground)
        return focusedIDs.first(where: eligible.contains) ?? foreground.first
    }

    mutating func recordFocus(_ id: String) {
        // During a Space animation AX may switch between the outgoing window,
        // the destination and a sibling. Resample when activation finishes.
        guard !awaitingSpace else { return }
        if let pendingID, id != pendingID { return }
        pendingID = nil
        focusedIDs.removeAll { $0 == id }
        focusedIDs.insert(id, at: 0)
        if focusedIDs.count > Self.historyLimit { focusedIDs.removeLast() }
    }

    mutating func order(_ candidates: [String], current: String?) -> [String] {
        let available = Set(candidates)
        var seen: Set<String> = []
        // Keep previously displayed but never focused windows stable as well.
        let ordered = ((current.map { [$0] } ?? []) + focusedIDs + previousOrder + candidates)
            .filter { available.contains($0) && seen.insert($0).inserted }
        if pendingID == nil { previousOrder = Array(ordered.prefix(Self.historyLimit)) }
        return ordered
    }
}

struct SwitcherSelection {
    private(set) var index = 0
    private(set) var revision = 0
    // False while the index is still the automatic first pick.
    private(set) var userMoved = false
    private var skippingCurrent = true

    mutating func begin(count: Int, verified: [Bool]? = nil, skippingCurrent: Bool = true) {
        invalidate()
        userMoved = false
        self.skippingCurrent = skippingCurrent
        index = initialIndex(count: count, verified: verified)
    }

    mutating func invalidate() { revision += 1 }

    // Prefer a window the background inventory already vetted. A brand-new window
    // can be excluded by the live refresh, which would cancel the whole switch.
    private func initialIndex(count: Int, verified: [Bool]? = nil) -> Int {
        let fallback = skippingCurrent ? 1 : 0
        guard count > fallback else { return 0 }
        guard let verified, verified.count == count else { return fallback }
        let candidates = fallback..<count
        return candidates.first { verified[$0] } ?? fallback
    }

    // A live MRU snapshot can correct the automatic pick, but after a manual
    // move preserve both the visible order and the selected window.
    mutating func refresh(previous: [String], ranked: [String], current: String?) -> [String]? {
        if userMoved { return reconcile(previous: previous, fresh: ranked) }
        skippingCurrent = current != nil
        index = initialIndex(count: ranked.count)
        return ranked
    }

    // Keep windows in their original order as details arrive, then append new
    // windows. Cancel if the chosen window is gone to avoid committing a neighbor.
    mutating func reconcile(previous: [String], fresh: [String], skippingCurrent: Bool? = nil) -> [String]? {
        if let skippingCurrent { self.skippingCurrent = skippingCurrent }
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
