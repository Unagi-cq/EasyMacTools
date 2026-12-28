import Foundation

let projects = ["company-platform-api – Main.kt", "company-platform-web – Main.kt", "Other"]
let shortened = SwitcherTitles.abbreviated(projects + [projects[0]])
precondition(shortened[projects[0]] == "…api – Main.kt")
precondition(shortened[projects[1]] == "…web – Main.kt")
precondition(shortened["Other"] == nil)
precondition(SwitcherTitles.abbreviated(["项目👩‍💻", "项目👩‍💻测试"]) == ["项目👩‍💻测试": "…测试"])
precondition(SwitcherTitles.abbreviated(["same", "same"]).isEmpty)

let display = CGSize(width: 1280, height: 720)
for showsPreviews in [true, false] {
    let sizes = SwitcherCardSize.allCases.map {
        SwitcherPanelLayout(visibleSize: display, windowCount: 8, showsPreviews: showsPreviews, size: $0)
    }
    precondition(sizes[0].selectionHeight > 0 && sizes[1].selectionHeight == 0)
    let crowded = SwitcherPanelLayout(visibleSize: display, windowCount: 100, showsPreviews: showsPreviews, size: .low)
    precondition(crowded.scrolls && crowded.panelSize.height <= display.height - 44)
    precondition(sizes[0].cardWidth < sizes[1].cardWidth && sizes[1].cardWidth < sizes[2].cardWidth)
    precondition(sizes.allSatisfy { !$0.scrolls && $0.columnCount * $0.rowCount >= 8 })
}
let many = SwitcherPanelLayout(visibleSize: display, windowCount: 75, showsPreviews: true, size: .high)
precondition(many.scrolls && many.columnCount * many.rowCount >= 75)
precondition(many.panelSize.width <= display.width && many.panelSize.height <= display.height)
print("PASS: all eight windows fit at each card size, and larger inventories retain scrollable rows")
import CoreGraphics
import Carbon

func cpuUsesDeltaNotLifetime() {
    let start = CPUTicks(user: 100, system: 100, idle: 800, nice: 0)
    let end = CPUTicks(user: 130, system: 110, idle: 860, nice: 0)
    precondition(end.utilization(since: start) == 0.4)
    precondition(start.utilization(since: start) == nil)
}

func cpuCounterWrap() {
    let start = CPUTicks(user: UInt32.max - 4, system: 0, idle: 0, nice: 0)
    let end = CPUTicks(user: 5, system: 0, idle: 10, nice: 0)
    precondition(end.utilization(since: start) == 0.5)
}

func memoryEstimate() {
    let reading = MemoryReading.estimate(internalPages: 500, purgeablePages: 100, wiredPages: 200,
                                          compressedPages: 100, pageSize: 4096, physicalMemory: 4096 * 1000)
    precondition(reading.used == 4096 * 700)
    precondition(reading.utilization == 0.7)
}

func memoryClampedAndNoUnderflow() {
    precondition(MemoryReading.estimate(internalPages: 1, purgeablePages: 10, wiredPages: 500,
              compressedPages: 1, pageSize: 1, physicalMemory: 100).used == 100)
}

func selectionWrap() {
    var selection = SwitcherSelection()
    selection.begin(count: 3)
    precondition(selection.index == 1)
    selection.cycle(count: 3)
    precondition(selection.index == 2)
    selection.cycle(count: 3)
    precondition(selection.index == 0)
    selection.cycle(count: 3)
    precondition(selection.index == 1)
    selection.begin(count: 1)
    precondition(selection.index == 0)
    selection.cycle(count: 1)
    precondition(selection.index == 0)
}

cpuUsesDeltaNotLifetime()
cpuCounterWrap()
memoryEstimate()
memoryClampedAndNoUnderflow()
selectionWrap()
var verifiedSelection = SwitcherSelection()
verifiedSelection.begin(count: 4, verified: [true, false, true, true])
precondition(verifiedSelection.index == 2)
verifiedSelection.begin(count: 3, verified: [true, false, false])
precondition(verifiedSelection.index == 1)
verifiedSelection.begin(count: 3, verified: [true])
precondition(verifiedSelection.index == 1)
verifiedSelection.begin(count: 3)
precondition(verifiedSelection.index == 1)

// Across displays, CG stacking order can be very different from focus history.
// Two windows from the same process are still independently promoted, but use
// one shared MRU list rather than each display's local ordering.
var recency = WindowRecency()
let browserA = "42:window:101"
let browserB = "42:window:102"
let editor = "55:window:201"
let terminal = "56:window:301"
let candidates = [browserA, browserB, editor, terminal]
precondition(recency.order(candidates, current: browserA) == candidates)
recency.recordFocus(browserA)
recency.recordFocus(editor)
recency.recordFocus(browserB)
precondition(recency.order(candidates, current: browserB) == [browserB, editor, browserA, terminal])
// Switching monitor or refreshing CG rank alone must not reshuffle the order.
precondition(recency.order([terminal, browserA, browserB, editor], current: browserB) == [browserB, editor, browserA, terminal])
recency.recordFocus(editor)
precondition(recency.order(candidates, current: editor) == [editor, browserB, browserA, terminal])
precondition(recency.order([browserB, terminal], current: nil) == [browserB, terminal])
precondition(recency.order(candidates, current: browserA) == [browserA, editor, browserB, terminal])
precondition(Set(recency.focusedIDs).count == recency.focusedIDs.count)
var noCurrent = SwitcherSelection()
noCurrent.begin(count: 4, skippingCurrent: false)
precondition(noCurrent.index == 0)
noCurrent.cycle(count: 4)
precondition(noCurrent.index == 1)
noCurrent.begin(count: 0, skippingCurrent: false)
precondition(noCurrent.reconcile(previous: [], fresh: [browserA, editor], skippingCurrent: true) == [browserA, editor])
precondition(noCurrent.index == 1)
print("PASS: global window MRU is independent of display stacking order; no eligible current window selects the first item")

let shortcutDomain = "com.unagi.easymactools.shortcut-test.\(UUID().uuidString)"
let shortcutDefaults = UserDefaults(suiteName: shortcutDomain)!
let defaultChord = ShortcutFormat.load(defaults: shortcutDefaults)
precondition(defaultChord.keyCode == UInt32(kVK_Tab) && defaultChord.modifiers == UInt32(optionKey))
precondition(ShortcutFormat.keyCaps(keyCode: defaultChord.keyCode, modifiers: defaultChord.modifiers) == ["左 Alt ⌥", "Tab"])
precondition(!ShortcutFormat.needsNativeTakeover(keyCode: defaultChord.keyCode, modifiers: defaultChord.modifiers))
shortcutDefaults.set(1, forKey: "switcherShortcutVersion")
shortcutDefaults.set(Int(cmdKey), forKey: "switcherModifiers")
shortcutDefaults.set(Int(kVK_Tab), forKey: "switcherKeyCode")
precondition(ShortcutFormat.load(defaults: shortcutDefaults).modifiers == UInt32(optionKey))
shortcutDefaults.set(Int(cmdKey), forKey: "switcherModifiers")
precondition(ShortcutFormat.load(defaults: shortcutDefaults).modifiers == UInt32(cmdKey))
shortcutDefaults.set(1, forKey: "switcherShortcutVersion")
shortcutDefaults.set(Int(kVK_ANSI_K), forKey: "switcherKeyCode")
precondition(ShortcutFormat.load(defaults: shortcutDefaults).keyCode == UInt32(kVK_ANSI_K))
precondition(ShortcutFormat.load(defaults: shortcutDefaults).modifiers == UInt32(cmdKey))
precondition(ShortcutFormat.reservedReason(keyCode: 12, modifiers: UInt32(cmdKey)) != nil)            // Cmd+Q
precondition(ShortcutFormat.reservedReason(keyCode: 49, modifiers: UInt32(cmdKey)) != nil)            // Cmd+Space
precondition(ShortcutFormat.reservedReason(keyCode: 126, modifiers: UInt32(controlKey)) != nil)       // Ctrl+Up
precondition(ShortcutFormat.reservedReason(keyCode: 21, modifiers: UInt32(cmdKey | shiftKey)) != nil) // Cmd+Shift+4
precondition(ShortcutFormat.reservedReason(keyCode: 48, modifiers: UInt32(optionKey)) == nil)         // default
precondition(ShortcutFormat.reservedReason(keyCode: 48, modifiers: UInt32(cmdKey)) == nil)            // Cmd+Tab stays allowed
precondition(ShortcutFormat.reservedReason(keyCode: 40, modifiers: UInt32(cmdKey | optionKey)) == nil) // Cmd+Opt+K
precondition(ShortcutFormat.keyName(76) == "Enter")
precondition(ShortcutFormat.keyName(117) == "⌦")
precondition(ShortcutFormat.keyName(64) == "F17")
precondition(ShortcutFormat.keyName(82) == "小键盘 0")
precondition(ShortcutFormat.keyName(48) == "Tab")
precondition(!ShortcutFormat.keyName(0).hasPrefix("键 "))  // A resolves on any layout
shortcutDefaults.removePersistentDomain(forName: shortcutDomain)
print("PASS: Left Alt+Tab default, old default migration, custom chords and forward-only selection")
var gate = ModifierReleaseGate()
precondition(!gate.observe(commandDown: false))
precondition(!gate.observe(commandDown: true))
precondition(!gate.observe(commandDown: false))
precondition(!gate.observe(commandDown: false))
precondition(gate.observe(commandDown: false))
precondition(ShortcutLeaseAction.decide(watchdogAlive: true, nativeEnabled: false) == .keep)
precondition(ShortcutLeaseAction.decide(watchdogAlive: true, nativeEnabled: true) == .repair)
precondition(ShortcutLeaseAction.decide(watchdogAlive: false, nativeEnabled: false) == .stop)
// Reproduce the exact logged failure: first shortcut accepted, AX trust drops
// immediately after app activation, second shortcut still must be accepted.
let beforeActivation = SwitcherAccessPolicy(enabled: true, registered: true, accessibilityTrusted: true)
let afterActivation = SwitcherAccessPolicy(enabled: true, registered: true, accessibilityTrusted: false)
precondition(beforeActivation.registrationAction == .maintain && beforeActivation.acceptsShortcut)
precondition(afterActivation.registrationAction == .maintain && afterActivation.acceptsShortcut)
precondition(afterActivation.shouldShowAccessibilityHelp)
precondition(SwitcherAccessPolicy(enabled: true, registered: false, accessibilityTrusted: false).registrationAction == .start)
precondition(SwitcherAccessPolicy(enabled: false, registered: true, accessibilityTrusted: true).registrationAction == .stop)
precondition(SwitcherAccessPolicy(enabled: false, registered: true, accessibilityTrusted: false).registrationAction == .stop)
precondition(!SwitcherAccessPolicy(enabled: false, registered: true, accessibilityTrusted: false).acceptsShortcut)
print("PASS: 8 logic tests (including AX true->false across consecutive shortcuts)")

var refreshedSelection = SwitcherSelection()
refreshedSelection.begin(count: 3)
let previousRevision = refreshedSelection.revision
precondition(refreshedSelection.reconcile(previous: ["first", "selected", "third"],
                                          fresh: ["third", "selected", "new AX window"]) == ["selected", "third", "new AX window"])
precondition(refreshedSelection.index == 0 && refreshedSelection.revision == previousRevision)
refreshedSelection.select(0, count: 3)  // the user picked "selected"
precondition(refreshedSelection.reconcile(previous: ["selected", "third", "new AX window"],
                                          fresh: ["third", "new AX window"]) == nil)
refreshedSelection.begin(count: 0)
let latestRevision = refreshedSelection.revision
precondition(latestRevision != previousRevision)
precondition(refreshedSelection.reconcile(previous: [], fresh: ["first", "second", "last"]) == ["first", "second", "last"])
precondition(refreshedSelection.index == 1)
refreshedSelection.invalidate()
precondition(refreshedSelection.revision != latestRevision)
print("PASS: latest windows preserve selection, remove stale rows, and invalidate older session revisions")
var automaticSelection = SwitcherSelection()
automaticSelection.begin(count: 3)  // automatic pick: index 1
precondition(automaticSelection.reconcile(previous: ["front", "helper", "doc"],
                                          fresh: ["front", "doc"]) == ["front", "doc"])
precondition(automaticSelection.index == 1)  // re-picked "doc", no cancel

// Two Chrome windows can have identical titles and overlapping frames. Their
// WindowServer IDs must stay distinct, and AX matching must be one-to-one.
let chromeRect = CGRect(x: 50, y: 50, width: 1100, height: 800)
let chromeWindows = [
    WindowRecord(id: 101, pid: 42, title: "新标签页", bounds: chromeRect, onScreen: true, rank: 0),
    WindowRecord(id: 102, pid: 42, title: "新标签页", bounds: chromeRect, onScreen: true, rank: 1)
]
precondition(Set(chromeWindows.map(\.identity)).count == 2)
let chromeHelpers = [
    WindowRecord(id: 201, pid: 42, title: "", bounds: CGRect(x: 0, y: 0, width: 1206, height: 89), onScreen: false, rank: 0),
    WindowRecord(id: 202, pid: 42, title: "", bounds: CGRect(x: 0, y: 0, width: 1710, height: 41), onScreen: false, rank: 1),
    WindowRecord(id: 203, pid: 42, title: "", bounds: CGRect(x: 0, y: 0, width: 1710, height: 46), onScreen: false, rank: 2),
    WindowRecord(id: 204, pid: 42, title: "", bounds: CGRect(x: 0, y: 0, width: 40, height: 40), onScreen: true, rank: 3),
    WindowRecord(id: 205, pid: 42, title: "", bounds: CGRect(x: 0, y: 0, width: 500, height: 500), onScreen: false, rank: 4)
]
precondition((chromeWindows + chromeHelpers).filter(\.isNormalCandidate).map(\.id) == [101, 102])
// Without screen recording a real window on a different Space loses its CG
// title. Space membership restores it without admitting a nameless backing
// surface or a toolbar anchored in the same Space.
let titlelessWindow = WindowRecord(id: 206, pid: 42, title: "", bounds: chromeRect, onScreen: false, rank: 5, hasSpace: true)
var toolbarInSpace = chromeHelpers[0]
toolbarInSpace.hasSpace = true
precondition(titlelessWindow.needsSpaceLookup && !titlelessWindow.isNormalCandidate)
precondition(!toolbarInSpace.isNormalCandidate)
precondition(chromeHelpers[4].needsSpaceLookup && !chromeHelpers[4].isNormalCandidate)
precondition(chromeWindows.allSatisfy { !$0.needsSpaceLookup })
var secondDesktop = titlelessWindow
secondDesktop.updateSpaces([3], current: [1, 2])
precondition(secondDesktop.isNormalCandidate && secondDesktop.otherSpace == true)
secondDesktop.updateSpaces([2, 3], current: [1, 2])
precondition(!secondDesktop.isNormalCandidate && secondDesktop.otherSpace == false)
secondDesktop.updateSpaces([3], current: nil)
precondition(!secondDesktop.isNormalCandidate && secondDesktop.otherSpace == nil)
secondDesktop.updateSpaces([], current: [1, 2])
precondition(!secondDesktop.isNormalCandidate && secondDesktop.otherSpace == nil)
precondition(WindowMatching.match(id: 101, title: "新标签页", bounds: chromeRect, records: chromeWindows, used: [])?.id == 101)
precondition(WindowMatching.match(id: 102, title: "新标签页", bounds: chromeRect, records: chromeWindows, used: [101])?.id == 102)
precondition(WindowMatching.match(id: 101, title: "新标签页", bounds: chromeRect, records: chromeWindows, used: [101]) == nil)
precondition(WindowMatching.match(id: nil, title: "新标签页", bounds: chromeRect, records: chromeWindows, used: []) == nil)
precondition(WindowMatching.match(id: nil, title: "新标签页", bounds: chromeRect, records: chromeWindows, used: [101])?.id == 102)
var movedChrome = WindowRecord(id: 103, pid: 42, title: "另一个窗口", bounds: chromeRect.offsetBy(dx: 300, dy: 100), onScreen: false, rank: 2)
movedChrome.updateSpaces([3], current: [1, 2])
precondition(movedChrome.isNormalCandidate) // A real window on another Space must not disappear.
precondition(movedChrome.allowsUnmatched(axEnumerationComplete: true))
// Successful AX scans must never duplicate a window by merging unrecognized
// onscreen helper CG surfaces; two separately confirmed AX IDs still survive.
let helperOverlay = WindowRecord(id: 207, pid: 42, title: "", bounds: chromeRect, onScreen: true, rank: 6)
precondition(helperOverlay.allowsUnmatched(axEnumerationComplete: false))
precondition(!helperOverlay.allowsUnmatched(axEnumerationComplete: true))
var staleNamedWindow = WindowRecord(id: 208, pid: 42, title: "WeChat", bounds: chromeRect, onScreen: false, rank: 7)
staleNamedWindow.updateSpaces([1], current: [1])
precondition(!staleNamedWindow.allowsUnmatched(axEnumerationComplete: false))
precondition(!staleNamedWindow.allowsUnmatched(axEnumerationComplete: true))
precondition(chromeWindows.allSatisfy { !$0.allowsUnmatched(axEnumerationComplete: true) })
print("PASS: unverified CG helpers and offscreen current-Space records excluded, confirmed cross-Space windows retained")
precondition(WindowMatching.match(id: nil, title: "", bounds: movedChrome.bounds, records: chromeWindows + [movedChrome], used: [])?.id == 103)
precondition(WindowMatching.match(id: nil, title: "另一个窗口", bounds: nil, records: [movedChrome], used: [])?.id == 103)
precondition(WindowMatching.match(id: 999, title: "另一个窗口", bounds: movedChrome.bounds, records: [movedChrome], used: []) == nil)
precondition(WindowMatching.compatibleTitles(" 新标签页 ", "新标签页"))
precondition(WindowMatching.compatibleTitles("", "新标签页"))
precondition(!WindowMatching.compatibleTitles("旧标签页", "新标签页"))
print("PASS: independent Chrome IDs, overlapping/duplicate titles, one-to-one and offscreen window matching")
print("PASS: two normal Chrome windows retained; hidden toolbars, helper windows and tiny surfaces excluded")

let cpuDetail = CPUTicks(user: 30, system: 10, idle: 55, nice: 5)
    .breakdown(since: CPUTicks(user: 0, system: 0, idle: 0, nice: 0))!
precondition(abs(cpuDetail.utilization - 0.45) < 0.000001)
precondition(cpuDetail.user == 0.3 && cpuDetail.system == 0.1 && cpuDetail.nice == 0.05)
let detailedMemory = MemoryReading.estimate(internalPages: 500, purgeablePages: 100, wiredPages: 200,
                                           compressedPages: 100, pageSize: 4096, physicalMemory: 4096 * 1000,
                                           externalPages: 20)
precondition(detailedMemory.application == 4096 * 400)
precondition(detailedMemory.wired == 4096 * 200 && detailedMemory.compressed == 4096 * 100)
precondition(detailedMemory.cachedEstimate == 4096 * 120 && detailedMemory.available == 4096 * 300)
let priorNetwork = NetworkCounters(incoming: 100, outgoing: 50)
let newNetwork = NetworkCounters(incoming: 2100, outgoing: 1050)
let rates = newNetwork.rates(since: priorNetwork, elapsed: 2)!
precondition(rates.download == 1000 && rates.upload == 500)
precondition(priorNetwork.rates(since: newNetwork, elapsed: 2) == nil)
precondition(newNetwork.rates(since: priorNetwork, elapsed: 0) == nil)
let liveInterfaces = NetworkCounters.readPhysicalInterfaces()
precondition(liveInterfaces != nil, "NET_RT_IFLIST2 should be readable")
precondition(!(liveInterfaces ?? [:]).isEmpty)
precondition(Preferences.modules(["memory", "cpu", "memory", "unknown"], fallback: []) == [.memory, .cpu])
let testDomain = "com.unagi.easymactools.test.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: testDomain)!
let settings = Preferences(defaults: defaults)
precondition(settings.menuModules == [.cpu, .memory])
settings.menuModules = [.network, .battery]
settings.dashboardModules = []
settings.interval = 3
settings.showIcons = false
let reloaded = Preferences(defaults: defaults)
precondition(reloaded.menuModules == [.network, .battery] && reloaded.dashboardModules.isEmpty)
precondition(reloaded.interval == 3 && !reloaded.showIcons)
settings.reset()
precondition(Preferences(defaults: defaults).dashboardModules == MonitorModule.allCases)
defaults.removePersistentDomain(forName: testDomain)
print("PASS: CPU breakdown, memory categories, network delta and preferences tests")
let monitor = SystemMonitor(preferences: settings)
RunLoop.main.run(until: Date().addingTimeInterval(1.2))
if let cpu = monitor.cpu, let memory = monitor.memory {
    precondition((0...1).contains(cpu))
    precondition((0...1).contains(memory.utilization))
    print("PASS: live CPU and memory sampling")
    print("Battery: \(monitor.battery?.fraction.map { String($0) } ?? "unavailable"), network: \(monitor.network != nil ? "available" : "unavailable")")
} else {
    print("Live sampling unavailable in this execution environment")
}

settings.interval = 2
precondition(monitor.interval == 2 && monitor.cpuHistory.isEmpty)
RunLoop.main.run(until: Date().addingTimeInterval(2.2))
precondition(monitor.cpuHistory.count <= 1)
defaults.removePersistentDomain(forName: testDomain)
print("PASS: live refresh interval change")

do {
    let domain = "com.unagi.cat-test." + UUID().uuidString
    let sandbox = UserDefaults(suiteName: domain)!
    defer { sandbox.removePersistentDomain(forName: domain) }
    let original = Preferences(defaults: sandbox)
    precondition(!original.desktopCat && !original.catTheme && !original.catSnap)
    original.desktopCat = true; original.catTheme = true; original.catOpacity = 0.61; original.catSnap = true
    original.catSize = 160
    let restored = Preferences(defaults: sandbox)
    precondition(restored.desktopCat && restored.catTheme && restored.catSnap)
    precondition(restored.catSize == 160 && restored.catOpacity == 0.61)
    restored.reset()
    precondition(!restored.catTheme && restored.desktopCat)
    print("PASS: independent desktop cat and monitor preferences")
}
