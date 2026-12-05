import Foundation

// Bounded local diagnostic trail. Only our registered shortcut IDs and lifecycle
// events are recorded, never arbitrary keystrokes or window titles.
enum ShortcutTrace {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/EasyMacTools/shortcuts.log")
    }
    static func write(_ message: String) {
        let file = url
        let fm = FileManager.default
        let line = Data((ISO8601DateFormatter().string(from: Date()) + " " + message + "\n").utf8)
        do {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            if !fm.fileExists(atPath: file.path) || size > 64 * 1024 {
                try line.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            }
        } catch { /* Diagnostics must never prevent normal input. */ }
    }
}
