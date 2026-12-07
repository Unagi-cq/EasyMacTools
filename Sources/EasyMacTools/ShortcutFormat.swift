import AppKit
import Carbon

enum ShortcutFormat {
    static let defaultKeyCode: UInt32 = 48
    static let defaultModifiers: UInt32 = UInt32(optionKey)

    static func isLeftOptionTab(keyCode: UInt32, modifiers: UInt32) -> Bool {
        keyCode == defaultKeyCode && modifiers == defaultModifiers
    }

    static func needsNativeTakeover(keyCode: UInt32, modifiers: UInt32) -> Bool {
        keyCode == defaultKeyCode && modifiers == UInt32(cmdKey)
    }

    // Older releases used Cmd+Tab as the default. Preserve other recorded chords.
    static func load(defaults: UserDefaults = .standard) -> (keyCode: UInt32, modifiers: UInt32) {
        let code = (defaults.object(forKey: "switcherKeyCode") as? NSNumber)?.uint32Value ?? defaultKeyCode
        let mods = (defaults.object(forKey: "switcherModifiers") as? NSNumber)?.uint32Value ?? defaultModifiers
        if defaults.integer(forKey: "switcherShortcutVersion") < 2 {
            defaults.set(2, forKey: "switcherShortcutVersion")
            if needsNativeTakeover(keyCode: code, modifiers: mods) {
                defaults.set(Int(defaultKeyCode), forKey: "switcherKeyCode")
                defaults.set(Int(defaultModifiers), forKey: "switcherModifiers")
                return (defaultKeyCode, defaultModifiers)
            }
        }
        return (code, mods)
    }

    static func keyCaps(keyCode: UInt32, modifiers: UInt32) -> [String] {
        var keys: [String] = []
        if modifiers & UInt32(controlKey) != 0 { keys.append("Ctrl") }
        if modifiers & UInt32(optionKey) != 0 {
            keys.append(isLeftOptionTab(keyCode: keyCode, modifiers: modifiers) ? "左 Alt ⌥" : "Alt ⌥")
        }
        if modifiers & UInt32(shiftKey) != 0 { keys.append("Shift ⇧") }
        if modifiers & UInt32(cmdKey) != 0 { keys.append("Cmd ⌘") }
        keys.append(keyName(keyCode))
        return keys
    }

    static func leftOptionHeld() -> Bool {
        CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Option))
            || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Option))
    }

    static func keyName(_ keyCode: UInt32) -> String {
        namedKeys[keyCode] ?? "键 \(keyCode)"
    }

    static func describe(keyCode: UInt32, modifiers: UInt32) -> String {
        keyCaps(keyCode: keyCode, modifiers: modifiers).joined(separator: " + ")
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        return carbon
    }

    static func isModifierKey(_ keyCode: UInt32) -> Bool {
        (54...63).contains(Int(keyCode))
    }

    static func hasPrimaryModifier(_ modifiers: UInt32) -> Bool {
        modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
    }

    // Chords that would break everyday editing or system features if taken
    // globally. Returns why, so the recorder can explain the rejection.
    static func reservedReason(keyCode: UInt32, modifiers: UInt32) -> String? {
        let cmd = UInt32(cmdKey), shift = UInt32(shiftKey), ctrl = UInt32(controlKey)
        let editing: Set<UInt32> = [0, 1, 3, 6, 7, 8, 9, 12, 13, 16, 17, 31, 35, 45, 43, 4, 46]  // A S F Z X C V Q W Y T O P N , H M
        if modifiers == cmd, editing.contains(keyCode) { return "这是常用的编辑或窗口快捷键" }
        if keyCode == 49, (modifiers == cmd || modifiers == ctrl) { return "这是 Spotlight 或输入法切换快捷键" }
        if modifiers == cmd | shift, [20, 21, 23].contains(keyCode) { return "这是系统截屏快捷键" }  // 3 4 5
        if modifiers == ctrl, (123...126).contains(keyCode) { return "这是调度中心和桌面切换快捷键" }
        return nil
    }

    private static let namedKeys: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "回车", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "Tab", 49: "空格", 50: "`", 51: "删除", 53: "Esc",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13",
        106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15", 118: "F4", 120: "F2", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
}

