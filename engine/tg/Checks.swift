import Foundation
import Network

// MARK: - the check

/// the way Telegram Desktop talks to the proxy, and req_pq_multi without encryption: Telegram answers resPQ
func check(host: String, port: UInt16, secret: [UInt8], dc: Int) -> Never {
    var initBytes = freshInit()
    initBytes[56..<60] = tagPadded[...]
    let idx = UInt16(bitPattern: Int16(dc))
    initBytes[60] = UInt8(idx & 0xff)
    initBytes[61] = UInt8(idx >> 8)
    let rev = Array(initBytes[8..<56].reversed())
    let enc = AESCTR(key: sha256(Array(initBytes[8..<40]) + secret), iv: Array(initBytes[40..<56]))
    let dec = AESCTR(key: sha256(Array(rev[0..<32]) + secret), iv: Array(rev[32..<48]))
    let encrypted = enc.update(initBytes)
    initBytes[56..<64] = encrypted[56..<64]

    let nonce = randomBytes(16)
    var body: [UInt8] = [0xf1, 0x8e, 0x7e, 0xbe] + nonce  // req_pq_multi
    var msg = [UInt8](repeating: 0, count: 8)  // auth_key_id 0
    let msgID = UInt64(Date().timeIntervalSince1970) << 32
    for i in 0..<8 { msg.append(UInt8((msgID >> (UInt64(i) * 8)) & 0xff)) }
    for i in 0..<4 { msg.append(UInt8((body.count >> (i * 8)) & 0xff)) }
    msg += body
    body = []
    var payload: [UInt8] = []
    for i in 0..<4 { payload.append(UInt8((msg.count >> (i * 8)) & 0xff)) }
    payload += msg
    let first = initBytes + enc.update(payload)

    let t0 = Date()
    var buf: [UInt8] = []
    func finish(_ ok: Bool, _ text: String) -> Never {
        print(text)
        exit(ok ? 0 : 1)
    }
    func attempt(_ n: Int) {
        connect(host, port, sni: nil) { conn in
            guard let conn else {
                if n >= 9 { finish(false, "FAIL: прокси не принимает соединения") }
                queue.asyncAfter(deadline: .now() + 0.5) { attempt(n + 1) }
                return
            }
            conn.send(content: Data(first), completion: .idempotent)
            func read() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, error in
                    if let data { buf += dec.update(Array(data)) }
                    if buf.count >= 4 {
                        let len = Int(le32(buf, 0) & 0x7fff_ffff)
                        if buf.count >= 4 + len, len >= 40 {
                            let m = Array(buf[4..<4 + len])
                            let ctor = le32(m, 20)
                            let dt = String(format: "%.2f", Date().timeIntervalSince(t0))
                            if ctor == 0x0516_2463 && Array(m[24..<40]) == nonce { finish(true, "OK resPQ from DC\(dc) in \(dt)s") }
                            finish(false, "unexpected reply ctor=\(String(ctor, radix: 16)) len=\(len)")
                        }
                    }
                    if done || error != nil {
                        finish(false, "FAIL: no reply in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s (got \(buf.count) bytes)")
                    }
                    read()
                }
            }
            read()
        }
    }
    attempt(0)
    // A direct WebSocket and three relays with both transports can precede the final TCP attempt.
    queue.asyncAfter(deadline: .now() + 35) {
        finish(false, "FAIL: no reply in 35s (got \(buf.count) bytes)")
    }
    dispatchMain()
}

// MARK: - STUN

/// a STUN binding request to stun.l.google.com:19302, the way Discord voice starts: OK if it answers. zapret
/// checks the path of voice with it, through its engine or past it
func stun() -> Never {
    let conn = NWConnection(host: "stun.l.google.com", port: 19302, using: .udp)
    let tid = randomBytes(12)
    let req: [UInt8] = [0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42] + tid
    var tries = 0
    func send() {
        tries += 1
        conn.send(content: Data(req), completion: .idempotent)
        conn.receive(minimumIncompleteLength: 20, maximumLength: 2048) { data, _, _, _ in
            if let d = data.map(Array.init), d.count >= 20, Array(d[8..<20]) == tid {
                print("OK")
                exit(0)
            }
        }
        queue.asyncAfter(deadline: .now() + 2) {
            if tries < 2 { send() } else { exit(1) }
        }
    }
    conn.stateUpdateHandler = { state in
        if case .ready = state { send() }
        if case .failed = state { exit(1) }
    }
    conn.start(queue: queue)
    queue.asyncAfter(deadline: .now() + 6) { exit(1) }
    dispatchMain()
}

/// Check each transport independently so a working HTTP fallback does not hide a TLS failure.
func paths(dc: Int) -> Never {
    typealias Attempt = (@escaping (RouteStage?) -> Void) -> Void

    func websocket(_ host: String, address: String? = nil, secure: Bool = true) -> Attempt {
        { done in
            var stage: RouteStage?
            openWebSocket(host, at: address, wait: 4, secure: secure, failure: { stage = $0 }) { ws in
                ws?.close()
                guard stage == .connection else { return done(stage) }
                // Network.framework reports a TLS timeout as an unfinished connection. Probe plain TCP
                // at the same address and port to distinguish a reachable port from a failed TCP path.
                var tcpStage: RouteStage?
                connect(address ?? host, 443, sni: nil, wait: 3, failure: { tcpStage = $0 }) { conn in
                    conn?.cancel()
                    done(conn == nil ? (tcpStage ?? .tcp) : .tls)
                }
            }
        }
    }

    var routes: [(String, Attempt)] = []
    if dc == 2 || dc == 4 {
        routes.append(("direct WSS", websocket("kws\(dc).web.telegram.org", address: wsAddress)))
    }
    for (index, relay) in relays.prefix(3).enumerated() {
        let host = "kws\(dc).\(relay)"
        routes.append(("relay \(index + 1) WSS", websocket(host)))
        routes.append(("relay \(index + 1) WS", websocket(host, secure: false)))
    }
    if let ip = dcAddresses[dc] {
        routes.append(("dc TCP", { done in
            var stage: RouteStage?
            connect(ip, 443, sni: nil, wait: 4, failure: { stage = $0 }) { conn in
                conn?.cancel()
                done(stage)
            }
        }))
    }

    queue.async {
        let group = DispatchGroup()
        var outcomes = Array<RouteStage?>(repeating: nil, count: routes.count)
        for (index, route) in routes.enumerated() {
            group.enter()
            route.1 { stage in
                outcomes[index] = stage
                group.leave()
            }
        }
        group.notify(queue: queue) {
            for (index, route) in routes.enumerated() {
                let stage = outcomes[index]
                print("\(stage == nil ? "ok" : "no") \(route.0) \(stage?.rawValue ?? "ready")")
            }
            exit(outcomes.contains(nil) ? 0 : 1)
        }
    }
    dispatchMain()
}
