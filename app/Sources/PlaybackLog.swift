import Foundation

enum PlaybackLog {
    static let url = URL.applicationSupportDirectory.appendingPathComponent("zapret-macos/YouTube.log")
    private static let queue = DispatchQueue(label: "zapret.video.log", qos: .utility)
    static func clear() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
    static func write(_ message: String) {
        let now = Date()
        queue.async {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let entry = formatter.string(from: now) + " " + message + "\n"
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let bytes = Data(entry.utf8)
                guard FileManager.default.fileExists(atPath: url.path) else { try bytes.write(to: url, options: .atomic); return }
                let handle = try FileHandle(forUpdating: url)
                defer { try? handle.close() }
                let prefix = try handle.read(upToCount: 19) ?? Data()
                let cutoff = formatter.string(from: now.addingTimeInterval(-604800))
                let size = try handle.seekToEnd()
                if size + UInt64(bytes.count) <= 240000 && String(decoding: prefix, as: UTF8.self) >= cutoff {
                    try handle.write(contentsOf: bytes)
                } else {
                    try handle.seek(toOffset: size > 120000 ? size - 120000 : 0)
                    let data = try handle.readToEnd() ?? Data()
                    let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").dropFirst(size > 120000 ? 1 : 0).filter {
                        String($0.prefix(19)) >= cutoff
                    }
                    try (lines.map { String($0) + "\n" }.joined() + entry).write(to: url, atomically: true, encoding: .utf8)
                }
            } catch { NSLog("YouTube log: %@", error.localizedDescription) }
        }
    }
}

struct PlaybackTracker {
    private var position = 0.0
    private var lastProgress = 0.0
    // A responsive WebView may keep returning the same frame indefinitely.
    private var lastAdvance = 0.0
    func needsRestart(at elapsed: Double) -> Bool { elapsed - lastAdvance >= 30 }

    private(set) var stalled = false
    private(set) var stalls = 0
    mutating func update(position current: Double, elapsed: Double, playing: Bool) -> String? {
        if current < position - 0.5 {
            // A new media timeline (for example after an ad).
            position = current
            lastProgress = elapsed
        }
        if current > position + 0.05 {
            lastAdvance = elapsed
            position = current
            let duration = elapsed - lastProgress
            lastProgress = elapsed
            if stalled {
                stalled = false
                return L("Воспроизведение восстановлено") + String(format: " · %.1f s", duration)
            }
        } else if !playing || current <= 0 {
            lastProgress = elapsed
        } else if elapsed - lastProgress >= 3 && !stalled {
            stalled = true
            stalls += 1
            return L("Видео остановилось")
        }
        return nil
    }
}
