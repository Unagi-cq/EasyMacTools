import Foundation

// Bounded local diagnostic trail. Only our registered shortcut IDs and lifecycle
// events are recorded, never arbitrary keystrokes or window titles.
enum ShortcutTrace {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/EasyMacTools/shortcuts.log")
    private static let queue = DispatchQueue(label: "com.unagi.easymactools.shortcut-log", qos: .utility)
    private static let timestamp = ISO8601DateFormatter()
    private static let maximumBytes = 64 * 1024

    static func write(_ message: String) {
        let date = Date()
        queue.async { append(message, at: date) }
    }

    static func flush() { queue.sync {} }

    private static func append(_ message: String, at date: Date) {
        let fm = FileManager.default
        let text = message.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let line = Data("\(timestamp.string(from: date)) \(text)\n".utf8)
        guard line.count <= maximumBytes else { return }
        let attributes = try? fm.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue
        do {
            if let size, size <= maximumBytes - line.count {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try line.write(to: url, options: .atomic)
            }
        } catch { /* Diagnostics must never prevent normal input. */ }
    }
}
