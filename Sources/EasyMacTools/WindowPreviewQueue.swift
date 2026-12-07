import Foundation

struct WindowPreviewQueue {
    struct Target: Equatable {
        let id: String
        let windowID: UInt32
    }

    struct Request: Equatable {
        let target: Target
        fileprivate let serial: Int
    }

    private var pending: [Target] = []
    private var priority: Target?
    private var active: Request?
    private var lastAttempt: [String: TimeInterval] = [:]
    private var serial = 0

    mutating func reset(targets: [Target] = []) {
        pending = targets
        priority = nil
        active = nil
        lastAttempt = [:]
    }

    mutating func prioritize(_ target: Target?, at time: TimeInterval) {
        priority = nil
        guard let target, target.id != active?.target.id else { return }
        if let previous = lastAttempt[target.id], time - previous < 0.8 { return }
        priority = target
    }

    mutating func next() -> Request? {
        guard active == nil else { return nil }
        let target: Target
        if let selected = priority {
            target = selected
            priority = nil
            pending.removeAll { $0.id == selected.id }
        } else {
            guard !pending.isEmpty else { return nil }
            target = pending.removeFirst()
        }
        serial += 1
        let request = Request(target: target, serial: serial)
        active = request
        return request
    }

    mutating func finish(_ request: Request, at time: TimeInterval) -> Bool {
        guard active == request else { return false }
        active = nil
        lastAttempt[request.target.id] = time
        return true
    }
}
