import Foundation
import CoreGraphics

struct WindowRecord {
    let id: UInt32
    let pid: Int32
    let title: String
    let bounds: CGRect
    let onScreen: Bool
    let rank: Int
    // A window may belong to another Space even after Chrome has ordered
    // it out. Unknown means the optional WindowServer query was unavailable.
    var orderedIn: Bool? = nil
    var hasSpace = false
    var isFullscreenToolbar = false
    private(set) var otherSpace: Bool? = nil
    var identity: String { "\(pid):window:\(id)" }
    // An untitled off-screen window needs stronger evidence because the
    // WindowServer list also contains backing surfaces and toolbars.
    var needsSpaceLookup: Bool {
        !onScreen && title.isEmpty && bounds.width >= 120 && bounds.height >= 100
    }
    var isNormalCandidate: Bool {
        !isFullscreenToolbar && bounds.width >= 120 && bounds.height >= 80
            && (onScreen || (otherSpace == true && orderedIn != false && (!title.isEmpty || needsSpaceLookup)))
    }

    // Space membership alone is not proof of a real off-screen window: backing
    // surfaces and toolbars often belong to the active Space as well.
    func allowsUnmatched(axEnumerationComplete: Bool) -> Bool {
        isNormalCandidate && (!axEnumerationComplete || otherSpace == true)
    }

    func includeInSnapshot(axComplete: Bool, cachedAX: Bool, wasOnOtherSpace: Bool,
                           minimized: Bool, hidden: Bool) -> Bool {
        guard !isFullscreenToolbar else { return false }
        if cachedAX && (minimized || hidden) { return true }
        if !onScreen && orderedIn == false { return false }
        if cachedAX && (onScreen || otherSpace == true) { return true }
        // A confirmed remote window may become visible before AX enumerates
        // it. The caller has already matched both its owner PID and window ID.
        if wasOnOtherSpace && onScreen && isNormalCandidate { return true }
        return allowsUnmatched(axEnumerationComplete: axComplete)
    }

    // Chrome's fullscreen toolbar can be a separate, ordered-in layer-0
    // window with no parent ID. Only suppress a narrow strip attached to
    // the top edge of the OS-designated owner, never an arbitrary sibling.
    func isTopStrip(of owner: WindowRecord) -> Bool {
        guard pid == owner.pid, id != owner.id, onScreen == owner.onScreen else { return false }
        let main = owner.bounds
        return bounds.height < main.height * 0.25 && bounds.width >= 4 * bounds.height
            && abs(bounds.minX - main.minX) <= 2 && abs(bounds.maxX - main.maxX) <= 2
            && bounds.minY <= main.minY + 2 && bounds.maxY >= main.minY - 2
    }

    mutating func markCachedOtherSpace() {
        hasSpace = true
        otherSpace = true
    }

    mutating func updateSpaces(_ memberships: [UInt64], current: Set<UInt64>?) {
        hasSpace = !memberships.isEmpty
        guard let current, !current.isEmpty, hasSpace else {
            otherSpace = nil
            return
        }
        otherSpace = current.isDisjoint(with: memberships)
    }
}

enum WindowMatching {
    static func sameBounds(_ lhs: CGRect, _ rhs: CGRect?) -> Bool {
        guard let rhs else { return false }
        return abs(lhs.minX - rhs.minX) < 4 && abs(lhs.minY - rhs.minY) < 4
            && abs(lhs.width - rhs.width) < 8 && abs(lhs.height - rhs.height) < 8
    }
    static func match(id: UInt32?, title: String, bounds: CGRect?, records: [WindowRecord], used: Set<UInt32>) -> WindowRecord? {
        if let id { return used.contains(id) ? nil : records.first { $0.id == id } }
        let available = records.filter { !used.contains($0.id) }
        let matchesBounds: (WindowRecord) -> Bool = { sameBounds($0.bounds, bounds) }
        let geometry = available.filter(matchesBounds)
        let exact = title.isEmpty ? [] : geometry.filter { $0.title == title }
        if exact.count == 1 { return exact[0] }
        if geometry.count == 1 { return geometry[0] }
        // Do not guess between overlapping windows with the same geometry.
        let named = title.isEmpty ? [] : available.filter { $0.title == title }
        return named.count == 1 ? named[0] : nil
    }

    // Focus recovery relies on the selected CG window still existing. Use
    // its current frame and reject conflicting titles when both are known.
    static func compatibleTitles(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        return left.isEmpty || right.isEmpty || left == right
    }
}
