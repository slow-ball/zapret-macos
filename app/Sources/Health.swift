import Foundation
import Network

/// Checks from the app itself, as the user: the same path a browser takes, through pf and the engine
enum Health {
    enum State: Equatable {
        case unknown, checking, ok(String?), fail

        var isOK: Bool { if case .ok = self { return true } else { return false } }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 10
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: c)
    }()

    /// DPI often lets the first ~16 KB through and then stalls, so the whole page must arrive
    static func videoEndpoint() async -> String {
        var request = URLRequest(url: URL(string: "https://redirector.googlevideo.com/generate_204")!)
        request.timeoutInterval = 4
        request.httpMethod = "HEAD"
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let (_, response) = try await session.data(for: request)
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
            return "HTTP \( (response as? HTTPURLResponse)?.statusCode ?? 0) · \(ms) ms"
        } catch let error as URLError {
            switch error.code {
            case .timedOut: return "timeout"
            case .cannotFindHost, .dnsLookupFailed: return "DNS"
            case .networkConnectionLost: return "connection lost"
            case .notConnectedToInternet: return "offline"
            case .secureConnectionFailed: return "TLS"
            default: return "URL \(error.errorCode)"
            }
        } catch { return "unknown" }
    }
    static func internetReady() async -> Bool {
        var request = URLRequest(url: URL(string: "https://www.apple.com/library/test/success.html")!)
        request.timeoutInterval = 3
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(decoding: data, as: UTF8.self).lowercased().contains("<title>success</title>")
    }

    private final class Timing: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var delay: Int?
        var ms: Int? { lock.withLock { delay } }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let last = metrics.transactionMetrics.last, let start = last.requestStartDate, let end = last.responseStartDate else { return }
            lock.withLock { delay = max(0, Int(end.timeIntervalSince(start) * 1000)) }
        }
    }
    static func youtube() async -> (State, PageOutcome, Int?, Int?) {
        let timing = Timing()
        let start = Date()
        guard let (data, response) = try? await session.data(from: URL(string: "https://www.youtube.com/")!, delegate: timing),
            let http = response as? HTTPURLResponse
        else { return (.fail, .failed, nil, nil) }
        let result = PageOutcome.classify(http.statusCode, bytes: data.count)
        if result == .limited { return (.unknown, result, nil, timing.ms) }
        if result == .failed { return (.fail, result, nil, timing.ms) }
        let speed = Double(data.count) / max(Date().timeIntervalSince(start), 0.05)
        return (.ok(speed > 1_000_000 ? L("\(megabytes(speed / 1_000_000)) МБ/с") : L("\(Int(speed / 1000)) КБ/с")), result, Int(speed / 1000), timing.ms)
    }

    static func videoSample(_ text: String) async -> String {
        guard let url = URL(string: text), url.scheme == "https", url.user == nil, url.password == nil,
            url.host?.lowercased().hasSuffix(".googlevideo.com") == true, url.path == "/videoplayback"
        else { return L("Нужна ссылка googlevideo.com на видеопоток") }
        var request = URLRequest(url: url)
        request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode),
                http.mimeType?.hasPrefix("video/") == true
            else { return L("Видеосервер отклонил запрос") }
            var count = 0
            for try await _ in bytes {
                count += 1
                if count == 65536 { return L("Первые 64 КБ видео получены") }
            }
        } catch { return L("Загрузка видео прервалась") }
        return L("Загрузка видео прервалась")
    }

    static func discord() async -> State {
        struct Gateway: Decodable { let url: URL }
        guard let (data, response) = try? await session.data(from: URL(string: "https://discord.com/api/v10/gateway")!),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let endpoint = try? JSONDecoder().decode(Gateway.self, from: data),
            endpoint.url.scheme == "wss", endpoint.url.host != nil
        else { return .fail }
        return .ok(nil)
    }

    /// Discord voice goes over UDP and the strategies look for STUN on ports 19294-19344:
    /// a STUN binding request to such a port shows whether that path works
    static func voice() async -> State {
        await withCheckedContinuation { (cont: CheckedContinuation<State, Never>) in
            let conn = NWConnection(host: "stun.l.google.com", port: 19302, using: .udp)
            let queue = DispatchQueue(label: "stun")
            var finished = false
            func finish(_ s: State) {
                guard !finished else { return }
                finished = true
                conn.cancel()
                cont.resume(returning: s)
            }
            var id = [UInt8](repeating: 0, count: 12)
            for i in id.indices { id[i] = UInt8.random(in: 0...255) }
            let request = Data([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42] + id)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    for _ in 0..<2 { conn.send(content: request, completion: .contentProcessed { _ in }) }
                    conn.receiveMessage { data, _, _, _ in
                        if let data, data.count >= 20, Array(data.prefix(2)) == [1, 1], Array(data[4..<8]) == [0x21, 0x12, 0xa4, 0x42],
                            Array(data[8..<20]) == id
                        {
                            finish(.ok(nil))
                        } else {
                            finish(.fail)
                        }
                    }
                case .failed, .cancelled:
                    finish(.fail)
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 3) { finish(.fail) }
        }
    }
}
