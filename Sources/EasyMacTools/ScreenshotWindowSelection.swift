import AppKit

/// Read-only snapshot taken before the screenshot overlays activate. The normal
/// window metadata/filtering is shared with the switcher, without its AX or
/// cross-Space queries. No title, app activation or additional permission needed.
struct ScreenshotWindowSelection {
    struct Target: Equatable {
        let id: CGWindowID
        let bounds: CGRect // AppKit global points, independent of Retina scale.
    }
    let targets: [Target] // Front to back, never grouped by application.

    init(records: [WindowRecord], primaryTop: CGFloat, excludedPID: pid_t, eligiblePIDs: Set<pid_t>) {
        targets = records.sorted { $0.rank < $1.rank }.compactMap { record in
            guard record.pid != excludedPID, eligiblePIDs.contains(record.pid),
                  record.onScreen, record.isNormalCandidate,
                  record.bounds.minX.isFinite, record.bounds.minY.isFinite,
                  record.bounds.width.isFinite, record.bounds.height.isFinite else { return nil }
            let bounds = CGRect(x: record.bounds.minX, y: primaryTop - record.bounds.maxY,
                                width: record.bounds.width, height: record.bounds.height)
            return Target(id: record.id, bounds: bounds)
        }
    }

    static func current() -> Self {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && !$0.isTerminated
        }
        let pids = Set(apps.map(\.processIdentifier))
        return Self(records: WindowCatalog.records(appPIDs: pids, checkSpaces: false),
                    primaryTop: NSScreen.screens.first?.frame.maxY ?? 0,
                    excludedPID: ProcessInfo.processInfo.processIdentifier, eligiblePIDs: pids)
    }

    func target(at point: CGPoint, on screen: CGRect) -> Target? {
        guard screen.contains(point), let target = targets.first(where: { $0.bounds.contains(point) }) else { return nil }
        // A window spanning mixed-scale displays is selected only on the display
        // under the pointer, following the screenshot module's one-display rule.
        let visible = target.bounds.intersection(screen)
        guard visible.width >= 24, visible.height >= 24 else { return nil }
        return Target(id: target.id, bounds: visible)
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
