import Foundation
import CoreGraphics

struct WindowRecord {
    let id: UInt32
    let pid: Int32
    let title: String
    let bounds: CGRect
    let onScreen: Bool
    let rank: Int
    var hasSpace = false
    private(set) var otherSpace: Bool? = nil
    var identity: String { "\(pid):window:\(id)" }
    // An untitled off-screen window needs stronger evidence because the
    // WindowServer list also contains backing surfaces and toolbars.
    var needsSpaceLookup: Bool {
        !onScreen && title.isEmpty && bounds.width >= 120 && bounds.height >= 100
    }
    var isNormalCandidate: Bool {
        bounds.width >= 120 && bounds.height >= 80
            && (onScreen || (otherSpace == true && (!title.isEmpty || needsSpaceLookup)))
    }

    // Space membership alone is not proof of a real off-screen window: backing
    // surfaces and toolbars often belong to the active Space as well.
    func allowsUnmatched(axEnumerationComplete: Bool) -> Bool {
        isNormalCandidate && (!axEnumerationComplete || otherSpace == true)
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
