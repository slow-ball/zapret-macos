import Foundation
import Network

@main
enum TelegramRoutesTests {
    static func main() {
        if CommandLine.arguments.count == 3 {
            testHeartbeat(port: UInt16(CommandLine.arguments[1])!, expectClose: CommandLine.arguments[2] == "silent")
        }
        var silent = SessionHealth()
        precondition(!silent.stalled(at: 3600))
        silent.sent(at: 1)
        precondition(!silent.stalled(at: 30) && silent.stalled(at: 31))
        var active = SessionHealth()
        active.received()
        active.sent(at: 0)
        precondition(!active.stalled(at: 300))
        active.sent(at: 300)
        active.sent(at: 306)
        precondition(!active.stalled(at: 307))
        active.received()
        for t in [310, 325, 340, 355] { active.sent(at: Double(t)) }
        precondition(active.stalled(at: 356))
        active.received()
        precondition(!active.stalled(at: 360) && silent.stalled(at: 360))
        let relay = "example.invalid"
        let ws = WSUpstream(conn: NWConnection(host: "127.0.0.1", port: 80, using: .tcp))
        var attempts: [Bool] = []
        func dial(_ host: String, _ secure: Bool, _ done: (WSUpstream?) -> Void) {
            precondition(host == "kws2.example.invalid")
            attempts.append(secure)
            done(secure ? nil : ws)
        }
        openRelay(relay, dc: 2, dial: dial) { precondition($0 === ws) }
        precondition(attempts == [true, false])
        attempts.removeAll()
        openRelay(relay, dc: 2, dial: dial) { precondition($0 === ws) }
        precondition(attempts == [false])
        attempts.removeAll()
        openRelay(relay, dc: 2, dial: { _, secure, done in
            attempts.append(secure)
            done(nil)
        }) { precondition($0 == nil) }
        precondition(attempts == [false, true])
        print("Telegram relay fallback passed")
    }

    static func testHeartbeat(port: UInt16, expectClose: Bool) -> Never {
        connect("127.0.0.1", port, sni: nil, wait: 2) { connection in
            guard let connection else { exit(2) }
            let upstream = WSUpstream(conn: connection)
            upstream.startHeartbeat(every: 0.25)
            upstream.receive { data in
                if data == nil { exit(expectClose ? 0 : 1) }
            }
            queue.asyncAfter(deadline: .now() + 1.5) { exit(expectClose ? 1 : 0) }
        }
        dispatchMain()
    }
}
