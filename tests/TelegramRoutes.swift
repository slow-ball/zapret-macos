import Network

@main
enum TelegramRoutesTests {
    static func main() {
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
}
