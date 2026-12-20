import Foundation

let wsAddress = "149.154.167.220"

/// relays of the community of tg-ws-proxy on Cloudflare: where a provider blocks the addresses of Telegram,
/// kwsN.<relay>/apiws still gets there. the list as tg-ws-proxy keeps it (letters shifted), the script adds a
/// fresher one in cf-domains.txt next to the binary
let relaysEncoded = [
    "virkgj.com", "vmmzovy.com", "mkuosckvso.com", "zaewayzmplad.com", "twdmbzcm.com", "awzwsldi.com", "clngqrflngqin.com",
    "tjacxbqtj.com", "bxaxtxmrw.com", "dmohrsgmohcrwb.com", "vwbmtmoi.com", "khgrre.com", "ulihssf.com", "tmhqsdqmfpmk.com",
    "xwuwoqbm.com", "orgcnunpj.com", "zhkuldz.com", "zypoljnslxa.com", "efabnxaowuzs.com", "zaftuzsftqdq.com",
]

func decodeRelay(_ s: String) -> String {
    guard s.hasSuffix(".com") else { return s }
    let p = s.dropLast(4)
    let n = p.filter { $0.isLetter }.count
    let shifted = p.map { c -> Character in
        guard let a = c.asciiValue, c.isLetter else { return c }
        let base: UInt8 = a >= 97 ? 97 : 65
        return Character(UnicodeScalar(UInt8((Int(a - base) - n % 26 + 26) % 26) + base))
    }
    return String(shifted) + ".co.uk"
}

var relays: [String] = {
    var list = relaysEncoded
    let file = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("cf-domains.txt")
    if let text = try? String(contentsOf: file, encoding: .utf8) {
        let fresh = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if fresh.count >= 3 { list = fresh }
    }
    return list.map(decodeRelay)
}()

/// the relay that answered last: tried first
var goodRelay: [Int: String] = [:]
/// relays that didn't answer lately: tried after the others for five minutes
var relayDown: [String: Date] = [:]
/// Use the last working transport on each relay, starting with TLS for new relays.
var relayUsesHTTP: Set<String> = []
/// ZAPRET_TG_VERBOSE=1: every session in the log, not only the ones Telegram didn't answer
let verbose = ProcessInfo.processInfo.environment["ZAPRET_TG_VERBOSE"] == "1"

/// direct ways to Telegram didn't answer: for ten minutes the relays go first, no waiting on what is blocked
var directDown: Date?

/// What the proxy learned, kept across restarts (sleep, a new network, an update): the relay that works for each
/// data center and since when the direct way is closed — so the first connection goes the right way at once —
/// and when Telegram last answered and last didn't: Telegram Desktop may be connected to a proxy that can't
/// reach Telegram, the script tells the two apart by this. A line per fact:
///   ok <unix time> · fail <unix time> · direct-down <unix time> · good <dc> <relay>
enum State {
    static var file: String?
    static var ok: Date?
    static var fail: Date?
    private static var saved = Date.distantPast

    static func load() {
        guard let file, let text = try? String(contentsOfFile: file, encoding: .utf8) else { return }
        func date(_ s: String) -> Date? { Double(s).map(Date.init(timeIntervalSince1970:)) }
        for line in text.split(separator: "\n") {
            let w = line.split(separator: " ").map(String.init)
            switch (w.first ?? "", w.count) {
            case ("ok", 2): ok = date(w[1])
            case ("fail", 2): fail = date(w[1])
            case ("direct-down", 2): directDown = date(w[1])
            case ("good", 3): if let dc = Int(w[1]), relays.contains(w[2]) { goodRelay[dc] = w[2] }
            default: break
            }
        }
    }

    /// Telegram answered: written at once when that is news, otherwise once a minute at most
    static func reached() {
        let news = fail.map { $0 >= (ok ?? .distantPast) } ?? false
        ok = Date()
        save(force: news)
    }

    static func failed() {
        // One silent route must not mark the entire proxy offline while another is healthy.
        let now = Date()
        if sessions.values.contains(where: { !$0.closed && now.timeIntervalSince($0.lastReply ?? .distantPast) < 30 }) { return }
        fail = now
        save()
    }

    /// in place: the folder belongs to root, only the file to the proxy
    static func save(force: Bool = true) {
        guard let file, force || Date().timeIntervalSince(saved) > 60 else { return }
        saved = Date()
        func t(_ d: Date?) -> String? { d.map { String(Int($0.timeIntervalSince1970)) } }
        var lines: [String] = []
        if let last = sessions.values.compactMap(\.lastReply).max(), let v = t(last) { lines.append("active-reply \(v)") }
        if let v = t(ok) { lines.append("ok \(v)") }
        if let v = t(fail) { lines.append("fail \(v)") }
        if let v = t(directDown) { lines.append("direct-down \(v)") }
        for (dc, r) in goodRelay.sorted(by: { $0.key < $1.key }) { lines.append("good \(dc) \(r)") }
        try? (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: false, encoding: .utf8)
    }
}
let dcAddresses: [Int: String] = [1: "149.154.175.50", 2: "149.154.167.51", 3: "149.154.175.100", 4: "149.154.167.91", 5: "149.154.171.5", 203: "91.105.192.100"]

/// As in tg-ws-proxy 1.12, retry community relays over HTTP if TLS stalls.
func openRelay(
    _ relay: String, dc: Int,
    dial: @escaping (String, Bool, @escaping (WSUpstream?) -> Void) -> Void = dialRelay,
    _ done: @escaping (WSUpstream?) -> Void
) {
    let host = "kws\(dc).\(relay)"
    let secure = !relayUsesHTTP.contains(relay)
    func established(_ ws: WSUpstream?, secure: Bool) {
        if ws != nil {
            if secure { relayUsesHTTP.remove(relay) } else { relayUsesHTTP.insert(relay) }
        }
        done(ws)
    }
    dial(host, secure) { ws in
        if let ws { return established(ws, secure: secure) }
        dial(host, !secure) { established($0, secure: !secure) }
    }
}

func dialRelay(_ host: String, _ secure: Bool, _ done: @escaping (WSUpstream?) -> Void) {
    openWebSocket(host, wait: 3, secure: secure, done)
}

extension Session {
    /// DC 2 and 4 over WebSocket to Telegram's own web servers (media: the -1 server first), then the relays on
    /// Cloudflare, then straight to the data center
    func reach(_ hello: ClientHello, _ done: @escaping (Upstream?, Bool) -> Void) {
        var direct: [String] = []
        if (hello.dc == 2 || hello.dc == 4) && (directDown.map { Date().timeIntervalSince($0) > 600 } ?? true) {
            if hello.media { direct.append("kws\(hello.dc)-1.web.telegram.org") }
            direct.append("kws\(hello.dc).web.telegram.org")
        }
        let now = Date()
        var viaRelay =
            relays.filter { relayDown[$0].map { now.timeIntervalSince($0) > 300 } ?? true }
            + relays.filter { relayDown[$0].map { now.timeIntervalSince($0) <= 300 } ?? false }
        if let good = goodRelay[hello.dc], let i = viaRelay.firstIndex(of: good) { viaRelay.insert(viaRelay.remove(at: i), at: 0) }
        var triedRelays = 0
        func next() {
            guard !closed else { return }
            if !direct.isEmpty {
                let d = direct.removeFirst()
                // where these addresses are blocked they don't answer at all: four seconds are enough
                return openWebSocket(d, at: wsAddress, wait: 4) { [self] ws in
                    if let ws {
                        via = "direct"
                        if directDown != nil {
                            directDown = nil
                            State.save()
                        }
                        return done(ws, true)
                    }
                    if direct.isEmpty {
                        directDown = Date()
                        State.save()
                    }
                    next()
                }
            }
            // three relays at most for one connection: each try may wait
            if !viaRelay.isEmpty && triedRelays < 3 {
                let r = viaRelay.removeFirst()
                triedRelays += 1
                // a relay that works answers within a second or two
                return openRelay(r, dc: hello.dc) { [self] ws in
                    if let ws {
                        via = r
                        relay = r
                        if goodRelay[hello.dc] != r {
                            goodRelay[hello.dc] = r
                            State.save()
                        }
                        relayDown[r] = nil
                        return done(ws, true)
                    }
                    relayDown[r] = Date()
                    if goodRelay[hello.dc] == r { goodRelay[hello.dc] = nil }
                    next()
                }
            }
            guard let ip = dcAddresses[hello.dc] else { return done(nil, false) }
            connect(ip, 443, sni: nil) { [self] c in
                via = "dc"
                done(c.map { TCPUpstream(conn: $0) }, false)
            }
        }
        next()
    }
}
