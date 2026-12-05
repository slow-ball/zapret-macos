import Foundation
import Network

@main
enum TelegramRoutesTests {
    static func main() {
        if CommandLine.arguments.count == 3 {
            testHeartbeat(port: UInt16(CommandLine.arguments[1])!, expectClose: CommandLine.arguments[2] == "silent")
        }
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
