import AppKit
import Carbon
import Darwin
import os

// The original switcher is owned by WindowServer, not an ordinary application shortcut.
// Resolve only the two narrowly scoped symbolic-hotkey functions at runtime.
struct NativeTabAPI {
    private typealias Get = @convention(c) (Int) -> Bool
    private typealias Set = @convention(c) (Int, Bool) -> Int32
    private let get: Get
    private let set: Set

    init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let getSymbol = dlsym(handle, "CGSIsSymbolicHotKeyEnabled"),
              let setSymbol = dlsym(handle, "CGSSetSymbolicHotKeyEnabled") else { return nil }
        get = unsafeBitCast(getSymbol, to: Get.self)
        set = unsafeBitCast(setSymbol, to: Set.self)
    }

    func snapshot() -> [Bool] { [get(1), get(2)] }
    @discardableResult func apply(_ states: [Bool], force: Bool = false) -> Bool {
        guard states.count == 2 else { return false }
        var okay = true
        for (id, state) in zip([1, 2], states) {
            if (force || get(id) != state), set(id, state) != 0 { okay = false }
        }
        return okay && snapshot() == states
    }
}

// Written by the pipe's readability handler, read by init after the semaphore.
private final class WatchdogHandshake: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false
    func record(_ data: Data) { lock.lock(); ready = data.first == 1; lock.unlock() }
    var isReady: Bool { lock.lock(); defer { lock.unlock() }; return ready }
}

// Child process restores the original states on parent death, including force quit.
// On normal shutdown the parent restores them itself and sends a disarm byte.
final class NativeTabLease {
    private let api: NativeTabAPI
    private let original: [Bool]
    private let child: Process
    private let pipe: Pipe
    enum Maintenance {
        case healthy, repaired, failed(String)
    }

    // WindowServer or Dock can change symbolic shortcut state during app activation.
    // Do not release Carbon registrations just because its state changed.
    func maintain() -> Maintenance {
        switch ShortcutLeaseAction.decide(watchdogAlive: child.isRunning, nativeEnabled: api.snapshot().contains(true)) {
        case .keep: return .healthy
        case .repair:
            return api.apply([false, false]) ? .repaired : .failed("系统快捷键重新启用后无法恢复接管")
        case .stop: return .failed("快捷键恢复保护进程已退出")
        }
    }

    init?() {
        guard let api = NativeTabAPI(), let executable = Bundle.main.executableURL else { return nil }
        self.api = api
        original = api.snapshot()
        child = Process()
        pipe = Pipe()
        child.executableURL = executable
        child.arguments = ["--restore-native-tab", original[0] ? "1" : "0", original[1] ? "1" : "0"]
        child.standardInput = pipe
        let ready = Pipe()
        child.standardOutput = ready
        let acknowledgement = DispatchSemaphore(value: 0)
        let handshake = WatchdogHandshake()
        let reader = ready.fileHandleForReading
        reader.readabilityHandler = { handle in
            // Signal on EOF too so an early exit fails fast. Only the child's ready byte
            // counts as success; EOF and child.isRunning alone do not.
            handshake.record(handle.availableData)
            acknowledgement.signal()
            handle.readabilityHandler = nil
        }
        do { try child.run() } catch { reader.readabilityHandler = nil; return nil }
        // Wait for the child to resolve the restoration API before handing over.
        guard acknowledgement.wait(timeout: .now() + 2) == .success, handshake.isReady, child.isRunning else {
            reader.readabilityHandler = nil
            try? pipe.fileHandleForWriting.close()
            if child.isRunning { child.terminate() }
            return nil
        }
    }

    func activate() -> Bool {
        guard child.isRunning, api.apply([false, false], force: true) else {
            stop()
            return false
        }
        return true
    }

    func reassert() -> Bool {
        child.isRunning && api.apply([false, false], force: true)
    }

    func stop() {
        guard child.isRunning else { _ = api.apply(original); return }
        if api.apply(original) {
            try? pipe.fileHandleForWriting.write(contentsOf: Data([1]))
        }
        try? pipe.fileHandleForWriting.close()
    }

    static func restoreIfNeeded(arguments: [String]) {
        guard arguments.count == 4, let api = NativeTabAPI() else { return }
        try? FileHandle.standardOutput.write(contentsOf: Data([1]))
        let command = FileHandle.standardInput.readDataToEndOfFile()
        if command.isEmpty { _ = api.apply([arguments[2] == "1", arguments[3] == "1"]) }
    }
}

private let shortcutSignature: OSType = 0x4D50554C // MPUL
private let probeSignature: OSType = 0x4D505052 // MPPR, never dispatched to onKey

final class GlobalShortcut {
    // Each feature owns its own dispatcher identity. Otherwise two handlers
    // sharing MPUL would both consume the first feature's events.
    private let signature: OSType
    private let allowShared: Bool
    init(signature: OSType = shortcutSignature, allowShared: Bool = true) {
        self.signature = signature; self.allowShared = allowShared
    }
    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var lease: NativeTabLease?
    var onKey: ((UInt32) -> Void)?
    private(set) var detail = "尚未注册"
    private let log = Logger(subsystem: "com.unagi.macpulse", category: "Shortcuts")
    private(set) var repairCount = 0
    private(set) var keyCode: UInt32 = ShortcutFormat.defaultKeyCode
    private(set) var modifiers: UInt32 = ShortcutFormat.defaultModifiers
    var isRegistered: Bool { handler != nil && keys.count == 1 }
    var needsNativeTakeover: Bool { ShortcutFormat.needsNativeTakeover(keyCode: keyCode, modifiers: modifiers) }
    private var shortcutName: String { ShortcutFormat.describe(keyCode: keyCode, modifiers: modifiers) }
    // Dispatcher target remains global when the frontmost application changes.
    private let eventTarget = GetEventDispatcherTarget()

    func reassertNativeReservation() -> Bool {
        guard let lease else { return false }
        let result = lease.reassert()
        ShortcutTrace.write("foreground handoff: native reassert=\(result)")
        return result
    }

    func maintain() -> String? {
        guard isRegistered else { return "快捷键注册已丢失" }
        // Custom shortcuts own no native reservation, so there is nothing to watch.
        guard let lease else { return nil }
        switch lease.maintain() {
        case .healthy: return nil
        case .repaired:
            repairCount += 1
            log.notice("Repaired native shortcut reservation (\(self.repairCount))")
            return nil
        case let .failed(reason):
            log.error("Shortcut maintenance failed: \(reason, privacy: .public)")
            return reason
        }
    }
    private(set) var requiresVerification = false

    private var otherSwitchers: [String] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
            let id = (app.bundleIdentifier ?? "").lowercased()
            let name = (app.localizedName ?? "").lowercased()
            return id.contains("alt-tab") || id.contains("alttab") || (id.contains("macpulse") || id.contains("easymactools")) || ["contexts", "witch", "hyperswitch", "switcher"].contains(name)
        }.compactMap(\.localizedName)
    }

    func confirmDelivery() {
        if requiresVerification {
            requiresVerification = false
            log.notice("Shared shortcut delivery confirmed")
            detail = "\(shortcutName) 共享注册 · 已收到快捷键"
        }
    }

    // Background: returns a lease whose watchdog is ready, or nil.
    static func prepareLease() -> NativeTabLease? { NativeTabLease() }

    // Main thread. Registers and immediately releases the chord to learn whether
    // Carbon accepts it right now. Cmd+Tab is skipped by callers: the system holds
    // it until the native lease releases it.
    static func probe(keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: probeSignature, id: 1),
                                         GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return status
    }

    // Main thread: install the handler and take over the configured chord.
    // Only an explicitly configured Cmd+Tab needs the native reservation lease; any other
    // chord registers directly without disabling the system switcher.
    func start(with prepared: NativeTabLease?, keyCode: UInt32, modifiers: UInt32) -> Bool {
        if isRegistered {
            if keyCode == self.keyCode && modifiers == self.modifiers {
                prepared?.stop()
                return true
            }
            stop()
        }
        if lease != nil { stop() }
        self.keyCode = keyCode
        self.modifiers = modifiers
        requiresVerification = false
        repairCount = 0
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(eventTarget, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            let owner = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            guard status == noErr, id.signature == owner.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            ShortcutTrace.write("Carbon \(pressed ? "down" : "up") id=\(id.id)")
            if pressed {
                // Carbon reports generic Option. Check the physical left key to
                // distinguish the default Windows-style Left Alt+Tab chord.
                if ShortcutFormat.isLeftOptionTab(keyCode: owner.keyCode, modifiers: owner.modifiers),
                   !ShortcutFormat.leftOptionHeld() {
                    return OSStatus(eventNotHandledErr)
                }
                owner.onKey?(id.id)
            }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { prepared?.stop(); detail = "快捷键事件处理器注册失败 (\(status))"; return false }
        if needsNativeTakeover {
            // The system shortcut must be released before Carbon registers the same chord.
            guard let newLease = prepared, newLease.activate() else {
                stop(); detail = "无法安全接管系统 Cmd+Tab，保留原生快捷键"; return false
            }
            lease = newLease
        } else {
            prepared?.stop()
        }
        let exclusiveStatus = registerShortcut(exclusive: true)
        ShortcutTrace.write("dispatcher exclusive registration status=\(exclusiveStatus)")
        if exclusiveStatus == noErr {
            log.notice("Exclusive shortcuts registered")
            detail = needsNativeTakeover ? "全局 \(shortcutName) 已注册 · 原生切换器已让出" : "全局 \(shortcutName) 已注册"
            return true
        }
        clearShortcut()
        let competitors = otherSwitchers
        if allowShared, exclusiveStatus == OSStatus(eventHotKeyExistsErr), competitors.isEmpty {
            // Dock/WindowServer may keep an exclusive reservation even after disabling
            // the symbolic shortcut. Standard Carbon registration can still be accepted,
            // but acceptance alone does not prove key delivery. Require a real keypress.
            let sharedStatus = registerShortcut(exclusive: false)
            ShortcutTrace.write("dispatcher shared registration status=\(sharedStatus)")
            if sharedStatus == noErr {
                requiresVerification = true
                log.notice("Shared shortcuts registered; awaiting delivery")
                detail = "共享快捷键已注册：30 秒内按 \(shortcutName) 验证"
                return true
            }
            stop()
            detail = "\(shortcutName) 注册失败 (\(sharedStatus))"
            return false
        }
        stop()
        let optionOnly = modifiers & ~UInt32(shiftKey) == UInt32(optionKey)
        let hint: String
        if exclusiveStatus != OSStatus(eventHotKeyExistsErr), optionOnly {
            // Some macOS releases refuse Option-only global hotkeys outright.
            hint = "当前系统不允许只用 Option 的全局快捷键，请点“自定义”换一个组合（例如 Ctrl+Option+Tab）"
        } else if competitors.isEmpty {
            hint = "可能有其他程序占用，解除绑定后可重试快捷键"
        } else {
            hint = "请先退出或解除绑定：" + competitors.joined(separator: "、")
        }
        detail = "\(shortcutName) 注册失败 (\(exclusiveStatus)) · " + hint
        return false
    }

    private func registerShortcut(exclusive: Bool) -> OSStatus {
        let (key, result) = register(code: keyCode, modifiers: modifiers, id: 1, exclusive: exclusive)
        guard let key else { return result == noErr ? OSStatus(eventInternalErr) : result }
        keys.append(key)
        return noErr
    }

    private func clearShortcut() {
        for ref in keys { UnregisterEventHotKey(ref) }
        keys.removeAll()
    }

    private func register(code: UInt32, modifiers: UInt32, id: UInt32, exclusive: Bool = true) -> (EventHotKeyRef?, OSStatus) {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: signature, id: id),
                                         eventTarget, exclusive ? UInt32(kEventHotKeyExclusive) : UInt32(kEventHotKeyNoOptions), &ref)
        return (status == noErr ? ref : nil, status)
    }

    func stop() {
        if isRegistered { ShortcutTrace.write("shortcut registration stopped") }
        clearShortcut()
        lease?.stop(); lease = nil
        requiresVerification = false
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }

    deinit { stop() }
}
