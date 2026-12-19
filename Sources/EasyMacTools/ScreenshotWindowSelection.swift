import AppKit

/// Screenshot targets include visible utility panels and popovers that should
/// not be offered by the app switcher. No AX calls or window titles are needed.
struct ScreenshotWindowSelection {
    struct Target: Equatable {
        let id: CGWindowID
        let bounds: CGRect // AppKit global points, independent of Retina scale.
    }
    let targets: [Target] // Front to back, never grouped by application.

    init(records: [WindowRecord], primaryTop: CGFloat, excludedPID: pid_t, eligiblePIDs: Set<pid_t>) {
        targets = records.sorted { $0.rank < $1.rank }.compactMap { record in
            guard record.pid != excludedPID, eligiblePIDs.contains(record.pid),
                  record.onScreen, record.bounds.width >= 24, record.bounds.height >= 24,
                  record.bounds.minX.isFinite, record.bounds.minY.isFinite,
                  record.bounds.width.isFinite, record.bounds.height.isFinite else { return nil }
            let bounds = CGRect(x: record.bounds.minX, y: primaryTop - record.bounds.maxY,
                                width: record.bounds.width, height: record.bounds.height)
            return Target(id: record.id, bounds: bounds)
        }
    }

    static func current() -> Self {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let records = info.enumerated().compactMap { rank, row -> WindowRecord? in
            guard let id = row[kCGWindowNumber as String] as? UInt32, id != 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid > 0,
                  let level = row[kCGWindowLayer as String] as? Int,
                  level >= 0, level <= NSWindow.Level.popUpMenu.rawValue,
                  level != NSWindow.Level.mainMenu.rawValue,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let data = row[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: data as CFDictionary) else { return nil }
            return WindowRecord(id: id, pid: pid, title: "", bounds: frame, onScreen: true, rank: rank)
        }
        let owners = Set(records.map(\.pid)).filter { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated, !app.isHidden, app.activationPolicy != .prohibited else { return false }
            return app.bundleIdentifier != "com.apple.dock" && app.bundleIdentifier != "com.apple.WindowManager"
        }
        return Self(records: records, primaryTop: NSScreen.screens.first?.frame.maxY ?? 0,
                    excludedPID: ProcessInfo.processInfo.processIdentifier, eligiblePIDs: owners)
    }

    func target(at point: CGPoint, on screen: CGRect, hit: CGWindowID? = nil) -> Target? {
        guard screen.contains(point) else { return nil }
        var front: Target?
        for target in targets where target.bounds.contains(point) {
            let visible = target.bounds.intersection(screen)
            guard visible.width >= 24, visible.height >= 24 else { continue }
            let clipped = Target(id: target.id, bounds: visible)
            if hit == nil || target.id == hit { return clipped }
            if front == nil { front = clipped }
        }
        return front
    }
}

/// Freeze the candidate at mouse-down. Small hand jitter remains a window click;
/// a deliberate drag permanently changes this gesture to custom region selection.
struct ScreenshotSelectionGesture {
    private(set) var start: CGPoint?
    private(set) var current: CGPoint?
    private(set) var isDragging = false
    private(set) var candidate: CGRect?
    static let dragThreshold: CGFloat = 4

    mutating func begin(at point: CGPoint, candidate: CGRect?) {
        start = point; current = point; self.candidate = candidate; isDragging = false
    }
    mutating func move(to point: CGPoint) {
        guard let start else { return }
        current = point
        if max(abs(point.x - start.x), abs(point.y - start.y)) >= Self.dragThreshold { isDragging = true }
    }
    func selection(clippedTo bounds: CGRect) -> CGRect? {
        guard let start, let current else { return nil }
        let selection: CGRect?
        if isDragging {
            selection = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                               width: abs(current.x - start.x), height: abs(current.y - start.y))
        } else { selection = candidate }
        guard let selection else { return nil }
        let clipped = selection.intersection(bounds)
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }
}
