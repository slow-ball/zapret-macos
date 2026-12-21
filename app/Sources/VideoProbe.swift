import Foundation
import WebKit

/// A short, muted playback in an ephemeral WebKit session. Only counters leave the page.
@MainActor
enum VideoProbe {
    // Install before any player script, including ad frames. The site can replace
    // the player or restore its own volume between two playback checks.
    static let silence = """
        (() => {
            const proto = HTMLMediaElement.prototype;
            for (const [key, value] of [["muted", true], ["volume", 0]]) {
                const descriptor = Object.getOwnPropertyDescriptor(proto, key);
                Object.defineProperty(proto, key, {
                    ...descriptor, set() { descriptor.set.call(this, value); }
                });
            }
            function mute(media) {
                if (!(media instanceof HTMLMediaElement)) return;
                if (!media.muted) media.muted = true;
                if (media.volume !== 0) media.volume = 0;
            }
            const play = proto.play;
            proto.play = function() {
                mute(this);
                return play.call(this);
            };
            for (const event of ["loadstart", "play", "playing", "volumechange"]) {
                document.addEventListener(event, e => mute(e.target), true);
            }
        })();
        """

    static func sample(
        extended: Bool = false, onMetrics: (@MainActor (Bool, Bool) -> Void)? = nil, onState: (@MainActor (String) -> Void)? = nil,
        cancelled: @Sendable () -> Bool = { false }
    ) async -> String {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .audio
        config.userContentController.addUserScript(
            WKUserScript(source: silence, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: extended ? 1920 : 480, height: extended ? 1080 : 270), configuration: config)
        // WebKit suspends video decoding in detached views. Keep the muted player behind other windows.
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        panel.contentView = view
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        defer {
            view.stopLoading()
            view.loadHTMLString("", baseURL: nil)
        }
        let url = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")!
        view.load(URLRequest(url: url, timeoutInterval: 10))
        let script = """
            (() => {
                const v = document.querySelector("video");
                if (!v || document.querySelector(".ad-showing")) return "unknown";
                v.muted = true;
                v.volume = 0;
                if (!v.muted || v.volume !== 0) return "unknown";
                if (v.ended) return {state:"ended", time:v.currentTime, buffer:0};
                if (v.paused) v.play().catch(() => {});

                if (!v.zapretCounters) {
                    const counts = {waiting:0, stalled:0, abort:0, loadstart:0};
                    v.zapretCounters = counts;
                    for (const event of Object.keys(counts))
                        v.addEventListener(event, () => counts[event]++);
                }
                const quality = v.getVideoPlaybackQuality?.();
                const frames = v.getVideoPlaybackQuality?.().totalVideoFrames || v.webkitDecodedFrameCount || 0;
                let buffer = 0;
                for(let i=0; i<v.buffered.length; i++) {
                    if(v.buffered.start(i)<=v.currentTime && v.buffered.end(i)>=v.currentTime)
                        buffer = v.buffered.end(i)-v.currentTime;
                }
                const resources = performance.getEntriesByType("resource").filter(r => {
                    try { return new URL(r.name).hostname.endsWith(".googlevideo.com"); } catch { return false; }
                });
                const protocols = resources.filter(r => ["h2","h3","http/1.1"].includes(r.nextHopProtocol));
                const last = resources.at(-1);
                const state = v.error ? "failed" : v.currentTime > 2 && frames > 15 && v.readyState >= 3
                    ? "played" : v.currentTime > 0 || v.buffered.length ? "stalled" : "unknown";
                return {state, frames, time:v.currentTime, buffer, height:v.videoHeight, dropped:quality?.droppedVideoFrames || 0,
                    ready:v.readyState, playing:!v.paused && !v.seeking && !v.ended,
                    ...v.zapretCounters, network:v.networkState, requests:resources.length,
                    gap:last ? Math.round((performance.now()-last.responseEnd)/1000) : -1,
                    proto:protocols.at(-1)?.nextHopProtocol || "-", error:v.error?.code || 0};
            })()
            """
        let start = ProcessInfo.processInfo.systemUptime
        let label = extended ? L("Длительный тест") : L("Проверка видео")
        let prefix = label + " · " + String(UUID().uuidString.prefix(5)) + " · "
        var tracker = PlaybackTracker()
        var samples: [(time: Double, frames: Int, drops: Int)] = []
        var bufferTrend = BufferTrend()
        var detail = ""
        var result = "unknown"
        var nextReport = 15.0
        var confirmed = false
        if extended { PlaybackLog.write(prefix + L("Начало проверки")) }
        defer {
            let status: String =
                switch result {
                case "played": L("Видео воспроизводится")
                case "failed", "stalled": L("Загрузка видео прервалась")
                case "cancelled": L("Проверка остановлена")
                default: L("Нет данных о видео")
                }
            PlaybackLog.write(prefix + status + " · stalls=\(tracker.stalls)" + detail)
        }
        var reported = "unknown"
        func report(_ value: String) {
            guard reported != value else { return }
            reported = value
            onState?(value)
        }
        while extended || ProcessInfo.processInfo.systemUptime - start < 12 {
            if cancelled() || Task.isCancelled { result = "cancelled"; return "unknown" }
            if extended && tracker.needsRestart(at: ProcessInfo.processInfo.systemUptime - start) {
                detail += " · no-progress=30s"
                result = tracker.stalled ? "stalled" : "unknown"
                report(result)
                break
            }
            do {
                try await Task.sleep(for: .milliseconds(500))
                guard view.url?.host == "www.youtube.com" else { continue }
                guard let info = try await view.evaluateJavaScript(script) as? [String: Any],
                    let state = info["state"] as? String, let time = info["time"] as? Double,
                    let buffer = info["buffer"] as? Double
                else { continue }
                if !time.isFinite || time < 0 { continue }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if state == "ended" { break }
                let proto = info["proto"] as? String ?? "-"
                let transport = ["h2", "h3", "http/1.1"].contains(proto) ? proto : "-"
                detail =
                    String(format: " · t=%.1fs buffer=%.1fs", time, buffer)
                    + " · \(info["height"] as? Int ?? 0)p · \(transport) · dropped=\(info["dropped"] as? Int ?? 0) ready=\(info["ready"] as? Int ?? 0)"
                if extended {
                    let frames = info["frames"] as? Int ?? 0
                    let drops = info["dropped"] as? Int ?? 0
                    samples.removeAll { elapsed - $0.time > 5 || frames < $0.frames || drops < $0.drops }
                    samples.append((elapsed, frames, drops))
                    let lag =
                        samples.first.map {
                            frames - $0.frames >= 25 && Double(drops - $0.drops) > 0.1 * Double(frames - $0.frames)
                        } ?? false
                    onMetrics?(info["error"] as? Int == 3 || (buffer >= 4 && lag), buffer < 0.25)
                    let keys = ["network", "waiting", "stalled", "abort", "loadstart", "requests", "gap"]
                    detail += " · " + keys.map { "\($0)=\(info[$0] as? Int ?? -1)" }.joined(separator: " ")
                }
                if extended && bufferTrend.record(buffer, playing: info["playing"] as? Bool == true) {
                    PlaybackLog.write(prefix + L("Буфер YouTube заканчивается") + detail)
                }
                if let event = tracker.update(position: time, elapsed: elapsed, playing: info["playing"] as? Bool == true) {
                    PlaybackLog.write(prefix + event + detail)
                }
                if tracker.stalled && state != "failed" { result = "stalled"; report(result); continue }
                if state == "failed" { result = state; report(result); detail += " error=\(info["error"] as? Int ?? 0)"; break }
                if state == "played" {
                    result = state
                    report(result)
                    if !extended { break }
                    if !confirmed { PlaybackLog.write(prefix + L("Видео воспроизводится") + detail); confirmed = true }
                } else if state == "stalled" {
                    result = state
                }
                if extended && elapsed >= nextReport {
                    PlaybackLog.write(prefix + L("Состояние плеера") + detail)
                    nextReport = elapsed + 15
                }
            } catch {
                if Task.isCancelled { result = "cancelled"; return "unknown" }
            }
        }
        return result
    }
}
