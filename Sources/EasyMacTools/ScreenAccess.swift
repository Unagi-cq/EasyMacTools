import AppKit
import Combine

/// Shared by screenshot controls and the switcher's live preview pipeline.
final class ScreenAccess: ObservableObject {
    static let shared = ScreenAccess()
    @Published private(set) var allowed: Bool
    // Notify preview consumers after the new value is readable.
    let changes = PassthroughSubject<Void, Never>()
    private let preflight: () -> Bool

    init(preflight: @escaping () -> Bool = CGPreflightScreenCaptureAccess) {
        self.preflight = preflight
        allowed = preflight()
    }

    @discardableResult func refresh() -> Bool {
        let current = preflight()
        if current != allowed {
            allowed = current
            changes.send()
        }
        return current
    }

    func request() {
        if !refresh() { _ = CGRequestScreenCaptureAccess() }
        refresh()
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
