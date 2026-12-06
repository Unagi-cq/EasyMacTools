import Foundation
import CoreGraphics

struct WindowRecord {
    let id: UInt32
    let pid: Int32
    let title: String
    let bounds: CGRect
    let onScreen: Bool
    let rank: Int
    var identity: String { "\(pid):window:\(id)" }
    // WindowServer also lists hidden toolbars, shadow surfaces and helper
    // windows. A titled document on another Space is still a real window;
    // invisible, unnamed backing surfaces are not.
    var isNormalCandidate: Bool {
        bounds.width >= 120 && bounds.height >= 80
            && (onScreen || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

enum WindowMatching {
    static func sameBounds(_ lhs: CGRect, _ rhs: CGRect?) -> Bool {
        guard let rhs else { return false }
        return abs(lhs.minX - rhs.minX) < 4 && abs(lhs.minY - rhs.minY) < 4
            && abs(lhs.width - rhs.width) < 8 && abs(lhs.height - rhs.height) < 8
    }
    static func match(id: UInt32?, title: String, bounds: CGRect?, records: [WindowRecord], used: Set<UInt32>) -> WindowRecord? {
        let available = records.filter { !used.contains($0.id) }
        if let id { return available.first { $0.id == id } }
        let matchesBounds: (WindowRecord) -> Bool = { sameBounds($0.bounds, bounds) }
        let geometry = available.filter(matchesBounds)
        let exact = title.isEmpty ? [] : geometry.filter { $0.title == title }
        if exact.count == 1 { return exact[0] }
        if geometry.count == 1 { return geometry[0] }
        // Do not guess between overlapping windows with the same geometry.
        let named = title.isEmpty ? [] : available.filter { $0.title == title }
        return named.count == 1 ? named[0] : nil
    }
}
