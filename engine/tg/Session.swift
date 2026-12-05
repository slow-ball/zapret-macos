import Foundation
import Network

// MARK: - a client of the proxy

/// one Telegram Desktop connection: its handshake, the way to Telegram, the two streams re-encrypted
final class Session {
    let client: NWConnection
    let secret: [UInt8]
    var upstream: Upstream?
    var closed = false
    /// the way it went (a relay, "direct", "dc") and how much went each way: a relay that takes the connection
    /// and passes nothing back is found by this
    var via = ""
    var relay: String?
    var dc = 0
    var lastReply: Date?
    var opened = Date()
    var up = 0
    var down = 0

    init(client: NWConnection, secret: [UInt8]) {
        self.client = client
        self.secret = secret
    }

    func start() {
        client.start(queue: queue)
        readExactly(64) { [self] h in
            guard let h else { return close() }  // the client gave up before its handshake
            guard let hello = readHello(h, secret: secret) else {
                log("bad handshake: another secret (an old proxy left in Telegram?) or protocol")
                return close()
            }
            let (relayInit, ciphers) = session(for: hello, secret: secret)
            dc = hello.dc
            reach(hello) { [self] up, ws in
                guard let up else {
                    log("DC\(hello.dc)\(hello.media ? " media" : ""): Telegram unreachable")
                    State.failed()
                    return close()
                }
                upstream = up
                opened = Date()
                up.send(relayInit)
                let splitter = ws ? Splitter(tag: hello.tag) : nil
                pumpUp(ciphers, splitter)
                up.receive { [self] data in
                    guard let data else { return close() }
                    if data.isEmpty { return }
                    lastReply = Date()
                    State.reached()
                    down += data.count
                    send(ciphers.toClient.update(ciphers.fromTelegram.update(data)))
                }
            }
        }
    }

    func pumpUp(_ ciphers: Ciphers, _ splitter: Splitter?) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, done, error in
            if let data, !data.isEmpty, let up = upstream {
                self.up += data.count
                let plain = ciphers.fromClient.update(Array(data))
                let out = ciphers.toTelegram.update(plain)
                if let splitter {
                    for part in splitter.split(cipher: out, plain: plain) { up.send(part) }
                } else {
                    up.send(out)
                }
            }
            if done || error != nil { return close() }
            pumpUp(ciphers, splitter)
        }
    }

    func send(_ bytes: [UInt8]) { client.send(content: Data(bytes), completion: .idempotent) }

    func readExactly(_ n: Int, _ done: @escaping ([UInt8]?) -> Void) {
        var got: [UInt8] = []
        func more() {
            client.receive(minimumIncompleteLength: 1, maximumLength: n - got.count) { data, _, isDone, error in
                if let data { got += Array(data) }
                if got.count == n { return done(got) }
                if isDone || error != nil { return done(nil) }
                more()
            }
        }
        more()
    }

    func close() {
        guard !closed else { return }
        closed = true
        let secs = Int(Date().timeIntervalSince(opened))
        if upstream != nil, up > 0, down == 0, secs >= 3 {
            // Telegram never answered: a relay that takes connections and passes nothing is set aside, the next
            // connection goes another way
            State.failed()
            log("DC\(dc) via \(via): no answer from Telegram in \(secs) s (sent \(up) B)")
            if let relay {
                relayDown[relay] = Date()
                if goodRelay[dc] == relay {
                    goodRelay[dc] = nil
                    State.save()
                }
            }
        } else if verbose, upstream != nil {
            log("DC\(dc) via \(via): \(secs) s, sent \(up) B, got \(down) B")
        }
        upstream?.close()
        client.cancel()
        sessions.removeValue(forKey: ObjectIdentifier(self))
        if lastReply != nil { State.save() }
    }
}

var sessions: [ObjectIdentifier: Session] = [:]

func serve(port: UInt16, secret: [UInt8]) -> Never {
    State.load()
    State.save()
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
    params.allowLocalEndpointReuse = true
    guard let listener = try? NWListener(using: params) else {
        log("can't listen on 127.0.0.1:\(port)")
        exit(1)
    }
    listener.newConnectionHandler = { conn in
        let s = Session(client: conn, secret: secret)
        sessions[ObjectIdentifier(s)] = s
        s.start()
    }
    listener.stateUpdateHandler = { state in
        if case .failed(let e) = state {
            log("listener failed: \(e)")
            exit(1)
        }
        if case .ready = state { log("listening on 127.0.0.1:\(port)") }
    }
    listener.start(queue: queue)
    dispatchMain()
}
