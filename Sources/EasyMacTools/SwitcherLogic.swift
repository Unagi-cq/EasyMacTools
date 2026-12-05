import Foundation

struct SwitcherSelection {
    private(set) var index = 0
    mutating func begin(count: Int, reverse: Bool) {
        index = count > 1 ? (reverse ? count - 1 : 1) : 0
    }
    mutating func cycle(count: Int, reverse: Bool) {
        guard count > 0 else { index = 0; return }
        index = (index + (reverse ? -1 : 1) + count) % count
    }
    mutating func select(_ index: Int, count: Int) {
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
