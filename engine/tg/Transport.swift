import Foundation
import Network

// MARK: - connections

let queue = DispatchQueue(label: "zapret-tg")

func log(_ s: String) {
    FileHandle.standardError.write(Data((ISO8601DateFormatter().string(from: Date()) + " " + s + "\n").utf8))
}

/// what Telegram is reached by: a WebSocket to its web servers, or the data center itself
protocol Upstream: AnyObject {
    func send(_ data: [UInt8])
    func receive(_ handler: @escaping ([UInt8]?) -> Void)
    func close()
}

/// a TCP connection straight to a data center
final class TCPUpstream: Upstream {
    let conn: NWConnection

    init(conn: NWConnection) { self.conn = conn }

    func send(_ data: [UInt8]) { conn.send(content: Data(data), completion: .idempotent) }

    func receive(_ handler: @escaping ([UInt8]?) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            if let data, !data.isEmpty { handler(Array(data)) }
            if done || error != nil { handler(nil) } else { self.receive(handler) }
        }
    }

    func close() { conn.cancel() }
}

/// a WebSocket written by hand: the name of the web server goes inside TLS and into Host while the
/// connection goes to a fixed address. our frames are masked, Telegram's are not
final class WSUpstream: Upstream {
    let conn: NWConnection
    /// what came but isn't a whole frame yet; the upgrade leaves here whatever followed its headers
    var buffer: [UInt8] = []

    private var heartbeat: DispatchSourceTimer?
    private var pendingPing: [UInt8]?

    init(conn: NWConnection) { self.conn = conn }

    func send(_ data: [UInt8]) { sendFrame(0x82, data) }

    private func sendFrame(_ opcode: UInt8, _ data: [UInt8]) {
        var frame: [UInt8] = [opcode]
        if data.count < 126 {
            frame.append(UInt8(data.count) | 0x80)
        } else if data.count < 65536 {
            let hi = UInt8(data.count >> 8), lo = UInt8(data.count & 0xff)
            frame += [UInt8(126 | 0x80), hi, lo]
        } else {
            frame.append(127 | 0x80)
            for i in (0..<8).reversed() { frame.append(UInt8((UInt64(data.count) >> (UInt64(i) * 8)) & 0xff)) }
        }
        let mask = randomBytes(4)
        frame += mask
        frame += data.enumerated().map { $0.element ^ mask[$0.offset & 3] }
        conn.send(content: Data(frame), completion: .idempotent)
    }

    func receive(_ handler: @escaping ([UInt8]?) -> Void) {
        startHeartbeat(every: 30)
        readFrames(handler)
    }

    func startHeartbeat(every interval: Double) {
        guard heartbeat == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if pendingPing != nil {
                log("WebSocket heartbeat timed out; reconnecting session")
                close()
                return
            }
            let ping = randomBytes(8)
            pendingPing = ping
            sendFrame(0x89, ping)
        }
        heartbeat = timer
        timer.resume()
    }

    private func readFrames(_ handler: @escaping ([UInt8]?) -> Void) {
        func drainFrames() -> Bool {
            while let frame = nextFrame() {
                guard let payload = frame else { handler(nil); return false }
                handler(payload)
            }
            return true
        }
        guard drainFrames() else { return }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            if let data { self.buffer += Array(data) }
            if done || error != nil {
                if drainFrames() { handler(nil) }
            } else {
                self.readFrames(handler)
            }
        }
    }

    /// the next whole frame: its payload ([] for control frames handled here), nil inside when it closes,
    /// nil outside when not all of it has come yet
    private func nextFrame() -> [UInt8]?? {
        guard buffer.count >= 2 else { return nil }
        let op = buffer[0] & 0x0f
        let masked = buffer[1] & 0x80 != 0
        var len = Int(buffer[1] & 0x7f)
        var at = 2
        if len == 126 {
            guard buffer.count >= 4 else { return nil }
            len = Int(buffer[2]) << 8 | Int(buffer[3])
            at = 4
        } else if len == 127 {
            guard buffer.count >= 10 else { return nil }
            len = 0
            for i in 2..<10 { len = len << 8 | Int(buffer[i]) }
            at = 10
        }
        var mask: [UInt8] = []
        if masked {
            guard buffer.count >= at + 4 else { return nil }
            mask = Array(buffer[at..<at + 4])
            at += 4
        }
        guard buffer.count >= at + len else { return nil }
        var payload = Array(buffer[at..<at + len])
        if masked { payload = payload.enumerated().map { $0.element ^ mask[$0.offset & 3] } }
        buffer.removeFirst(at + len)
        switch op {
        case 0x8: return .some(nil)  // close
        case 0x9:
            sendFrame(0x8a, payload)
            return .some([])
        case 0xa:
            if pendingPing == payload { pendingPing = nil }
            return .some([])
        default: return .some(payload)
        }
    }

    func close() {
        heartbeat?.cancel()
        heartbeat = nil
        conn.cancel()
    }

    deinit { heartbeat?.cancel() }
}

enum RouteStage: String {
    case dns, tcp, tls, connection, websocket
}

/// opens a TCP connection, TLS with the name `sni` if given; the handler gets it ready, or nil after `wait` seconds
func connect(_ host: String, _ port: UInt16, sni: String?, wait: Double = 8, failure: ((RouteStage) -> Void)? = nil, _ done: @escaping (NWConnection?) -> Void) {
    var tls: NWProtocolTLS.Options?
    if let sni {
        tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls!.securityProtocolOptions, sni)
        // TLS 1.2: the hello of TLS 1.3 on macOS 26 carries a post-quantum key and takes two packets, and some
        // providers silently drop such handshakes to Cloudflare. Telegram's own encryption is inside anyway
        sec_protocol_options_set_max_tls_protocol_version(tls!.securityProtocolOptions, .TLSv12)
    }
    let tcp = NWProtocolTCP.Options()
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 30
    tcp.keepaliveInterval = 10
    tcp.keepaliveCount = 3
    let params = NWParameters(tls: tls, tcp: tcp)
    let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: params)
    var finished = false
    func finish(_ stage: RouteStage? = nil) {
        guard !finished else { return }
        finished = true
        conn.stateUpdateHandler = nil
        if let stage {
            failure?(stage)
            conn.cancel()
            done(nil)
        } else {
            done(conn)
        }
    }
    let unavailable: RouteStage = sni == nil ? .tcp : .connection
    conn.stateUpdateHandler = { state in
        switch state {
        case .ready: finish()
        case .failed(let error), .waiting(let error):
            switch error {
            case .dns: finish(.dns)
            case .tls: finish(.tls)
            default: finish(unavailable)
            }
        case .cancelled: finish(unavailable)
        default: break
        }
    }
    conn.start(queue: queue)
    queue.asyncAfter(deadline: .now() + wait) { finish(unavailable) }
}

/// the upgrade to WebSocket at `domain`/apiws, at `address` (or where the name points): the handler gets the
/// WebSocket, or nil
func openWebSocket(_ domain: String, at address: String? = nil, wait: Double = 8, secure: Bool = true, failure: ((RouteStage) -> Void)? = nil, _ done: @escaping (WSUpstream?) -> Void) {
    let deadline = DispatchTime.now() + wait
    connect(address ?? domain, secure ? 443 : 80, sni: secure ? domain : nil, wait: wait, failure: failure) { conn in
        guard let conn else { return done(nil) }
        var finished = false
        func finish(_ ws: WSUpstream?) {
            guard !finished else { return }
            finished = true
            if ws == nil {
                failure?(.websocket)
                conn.cancel()
            }
            done(ws)
        }
        queue.asyncAfter(deadline: deadline) { finish(nil) }
        let key = Data(randomBytes(16)).base64EncodedString()
        let req = "GET /apiws HTTP/1.1\r\nHost: \(domain)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary\r\n\r\n"
        conn.send(content: Data(req.utf8), completion: .idempotent)
        var head: [UInt8] = []
        func readHead() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isDone, error in
                guard !finished else { return }
                if let data { head += Array(data) }
                if let end = head.firstRange(of: Array("\r\n\r\n".utf8)) {
                    let status = String(decoding: head[..<end.lowerBound], as: UTF8.self)
                    guard status.hasPrefix("HTTP/1.1 101") else {
                        return finish(nil)
                    }
                    let ws = WSUpstream(conn: conn)
                    // whatever came after the headers is the beginning of the frames
                    ws.buffer = Array(head[end.upperBound...])
                    return finish(ws)
                }
                if isDone || error != nil || head.count > 16384 {
                    return finish(nil)
                }
                readHead()
            }
        }
        readHead()
    }
}
