// zapret-tg: the Telegram proxy of zapret-macos, without Python.
//
// Telegram Desktop connects to it as to an MTProto proxy (obfuscated2, a "dd" secret). It reads the client's
// 64-byte handshake, learns the data center, and carries the traffic to Telegram re-encrypted: over WebSocket to
// the web servers of Telegram (kwsN.web.telegram.org/apiws, reached at 149.154.167.220 with the name inside TLS:
// a DNS that lies about the name changes nothing) for DC 2 and 4; where those don't answer, and for the other
// data centers, over the community's WebSocket relays on Cloudflare; straight to the data center last. The
// protocol is the one of Flowseal's tg-ws-proxy (MIT), written anew.
//
//   zapret-tg serve <port> <secret: 32 hex> [state] the proxy on 127.0.0.1; what it learned goes to the file
//                                                   state (see State) and is read back on start
//   zapret-tg check <host> <port> <secret> [dc]     a handshake like Telegram Desktop's and the first request of
//                                                   authorization through the proxy: OK if Telegram answered
//   zapret-tg paths [dc]                            every way to Telegram, which of them answer
//   zapret-tg relays                                the relays' domains, a line each (zapret leaves them alone)
//   zapret-tg stun                                  a STUN request like Discord voice's: OK if it is answered

import Foundation

// MARK: - main

func proxyKey(_ value: String) -> [UInt8]? {
    if value == "--local-key" {
        guard let key = try? String(contentsOfFile: "/opt/zapret-macos/telegram/secret", encoding: .utf8) else { return nil }
        return hexBytes(key.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return hexBytes(value)
}
let args = CommandLine.arguments
switch (args.count > 1 ? args[1] : "", args.count) {
case ("key-file-support", 2): exit(0)
case ("serve", 4), ("serve", 5):
    guard let port = UInt16(args[2]), let secret = proxyKey(args[3]), secret.count == 16 else {
        print("zapret-tg serve <port> <secret: 32 hex> [state]")
        exit(2)
    }
    if args.count == 5 { State.file = args[4] }
    serve(port: port, secret: secret)
case ("relays", 2):
    for r in relays { print(r) }
case ("paths", 2), ("paths", 3):
    paths(dc: args.count == 3 ? Int(args[2]) ?? 2 : 2)
case ("stun", 2):
    stun()
case ("check", 5), ("check", 6):
    guard let port = UInt16(args[3]), let secret = proxyKey(args[4]), secret.count == 16 else {
        print("zapret-tg check <host> <port> <secret> [dc]")
        exit(2)
    }
    check(host: args[2], port: port, secret: secret, dc: args.count == 6 ? Int(args[5]) ?? 2 : 2)
default:
    print(
        "zapret-tg serve <port> <secret: 32 hex> [state]\nzapret-tg check <host> <port> <secret> [dc]\nzapret-tg paths [dc]\nzapret-tg relays\nzapret-tg stun")
    exit(2)
}
