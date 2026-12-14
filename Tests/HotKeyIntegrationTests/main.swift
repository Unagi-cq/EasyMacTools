import AppKit
import Carbon

func check(_ condition: @autoclosure () -> Bool, _ message: String = "", line: Int = #line) {
    if !condition() { fputs("FAIL Carbon integration test line \(line): \(message)\n", stderr); exit(1) }
}

// Deliver real Carbon events through the dispatcher without posting keystrokes
// or changing the foreground app. This catches cross-feature signature mistakes.
_ = NSApplication.shared
let firstSignature: OSType = 0x454D5431
let secondSignature: OSType = 0x454D5432
let first = GlobalShortcut(signature: firstSignature, allowShared: false)
let second = GlobalShortcut(signature: secondSignature, allowShared: false)
let testModifiers = UInt32(controlKey | optionKey | shiftKey)
var firstCount = 0, secondCount = 0
first.onKey = { _ in firstCount += 1 }; second.onKey = { _ in secondCount += 1 }
check(first.start(with: nil, keyCode: 79, modifiers: testModifiers), "First isolated registration: \(first.detail)")
check(second.start(with: nil, keyCode: 80, modifiers: testModifiers), "Second isolated registration: \(second.detail)")
func deliver(_ signature: OSType) {
    var event: EventRef?
    check(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
    guard let event else { fatalError("No Carbon event") }
    defer { ReleaseEvent(event) }
    var id = EventHotKeyID(signature: signature, id: 1)
    check(SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id) == noErr)
    _ = SendEventToEventTarget(event, GetEventDispatcherTarget())
}
deliver(firstSignature)
check(firstCount == 1 && secondCount == 0, "First event dispatched only to first feature")
deliver(secondSignature)
check(firstCount == 1 && secondCount == 1, "Second event dispatched only to second feature")
first.stop()
deliver(secondSignature)
check(secondCount == 2, "Stopping one feature preserves the other registration")
second.stop()
print("PASS: independent Carbon handlers, exclusive registrations and independent teardown")
