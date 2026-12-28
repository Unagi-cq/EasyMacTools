import AppKit
import ApplicationServices

// Observe only the foreground application. Unlike a polling AXWindows scan,
// this also catches focus changes between two windows of the same application
// without creating background work while the desktop is idle.
final class FocusedWindowTracker {
    var onFocus: ((String) -> Void)?
    private let queue = DispatchQueue(label: "com.unagi.easymactools.focus-history", qos: .userInitiated)
    private var pid: pid_t?
    private var observer: AXObserver?
    private var generation = 0
    private var currentID: String?
    private var sampleRevision = 0
    private var reading = false
    private var readAgain = false

    // Lifecycle and callbacks run on the main run loop; AX IPC runs on queue.
    func follow(_ newPID: pid_t?) {
        guard pid != newPID else { sample(); return }
        stop()
        guard let newPID else { return }
        pid = newPID
        let version = generation
        sample()
        queue.async { [weak self] in
            guard let self else { return }
            var candidate: AXObserver?
            let created = AXObserverCreate(newPID, { _, _, _, context in
                guard let context else { return }
                Unmanaged<FocusedWindowTracker>.fromOpaque(context).takeUnretainedValue().sample()
            }, &candidate)
            guard created == .success, let candidate else { return }
            let application = AXUIElementCreateApplication(newPID)
            AXUIElementSetMessagingTimeout(application, 0.2)
            let context = Unmanaged.passUnretained(self).toOpaque()
            let registered = AXObserverAddNotification(candidate, application,
                                                       kAXFocusedWindowChangedNotification as CFString, context)
            guard registered == .success else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == version, self.pid == newPID else { return }
                self.observer = candidate
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(candidate), .commonModes)
                // Cover a window change between the initial read and registration.
                self.sample()
            }
        }
    }

    func identity(for foregroundPID: pid_t?) -> String? {
        foregroundPID == pid ? currentID : nil
    }

    func invalidateSample() {
        sampleRevision += 1
        currentID = nil
    }

    func sample() {
        guard let pid else { return }
        if reading { readAgain = true; return }
        reading = true
        let revision = sampleRevision
        let version = generation
        queue.async { [weak self] in
            let identity = WindowCatalog.focusedWindowIdentity(pid: pid)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == version, self.pid == pid else { return }
                self.reading = false
                // A delayed AX reply from an old foreground app must never
                // overwrite the global most-recently-used order.
                if self.sampleRevision == revision, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                    self.currentID = identity
                    if let identity { self.onFocus?(identity) }
                }
                if self.readAgain {
                    self.readAgain = false
                    self.sample()
                }
            }
        }
    }

    func stop() {
        generation += 1
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = nil
        currentID = nil
        reading = false
        readAgain = false
    }

    deinit { stop() }
}
