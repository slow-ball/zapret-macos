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
                var data = (try? Data(contentsOf: url)) ?? Data()
                data.append(Data(entry.utf8))
                if data.count > 240_000, let index = data.dropFirst(120_000).firstIndex(of: 10) { data.removeSubrange(...index) }
                try data.write(to: url, options: .atomic)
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
