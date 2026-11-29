import CommonCrypto
import Foundation

/// four bytes at `i`, little-endian (spelled out: older compilers give up on the one-line expression)
func le32(_ b: [UInt8], _ i: Int) -> UInt32 {
    var v = UInt32(b[i])
    v |= UInt32(b[i + 1]) << 8
    v |= UInt32(b[i + 2]) << 16
    v |= UInt32(b[i + 3]) << 24
    return v
}

// MARK: - crypto

/// AES-256-CTR with a big-endian counter, as MTProto's obfuscation wants it; one stream, updated piece by piece.
/// Sendable by hand: every stream is used on the one serial queue of the proxy
final class AESCTR: @unchecked Sendable {
    private var ref: CCCryptorRef?

    init(key: [UInt8], iv: [UInt8]) {
        CCCryptorCreateWithMode(
            CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
            iv, key, key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &ref)
    }

    deinit { if let ref { CCCryptorRelease(ref) } }

    func update(_ data: [UInt8]) -> [UInt8] {
        guard !data.isEmpty else { return [] }
        var out = [UInt8](repeating: 0, count: data.count)
        var moved = 0
        CCCryptorUpdate(ref, data, data.count, &out, out.count, &moved)
        return out
    }
}

func sha256(_ data: [UInt8]) -> [UInt8] {
    var h = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    CC_SHA256(data, CC_LONG(data.count), &h)
    return h
}

func randomBytes(_ n: Int) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: n)
    _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
    return b
}

func hexBytes(_ s: String) -> [UInt8]? {
    let c = Array(s.utf8)
    guard c.count % 2 == 0 else { return nil }
    var out: [UInt8] = []
    for i in stride(from: 0, to: c.count, by: 2) {
        guard let b = UInt8(String(decoding: c[i..<i + 2], as: UTF8.self), radix: 16) else { return nil }
        out.append(b)
    }
    return out
}

// MARK: - the handshake

let tagAbridged: [UInt8] = [0xef, 0xef, 0xef, 0xef]
let tagIntermediate: [UInt8] = [0xee, 0xee, 0xee, 0xee]
let tagPadded: [UInt8] = [0xdd, 0xdd, 0xdd, 0xdd]

/// a random 64-byte handshake nothing could mistake for another protocol
func freshInit() -> [UInt8] {
    while true {
        let r = randomBytes(64)
        let start = Array(r[0..<4])
        if r[0] == 0xef || [Array("HEAD".utf8), Array("POST".utf8), Array("GET ".utf8), Array("OPTI".utf8), tagIntermediate, tagPadded,
            [0x16, 0x03, 0x01, 0x02]].contains(start) || r[4..<8].allSatisfy({ $0 == 0 }) {
            continue
        }
        return r
    }
}

/// the four ciphers of a session: from the client, to the client, to Telegram, from Telegram
struct Ciphers {
    let fromClient, toClient, toTelegram, fromTelegram: AESCTR
}

struct ClientHello {
    let dc: Int
    let media: Bool
    let tag: [UInt8]
    let keyIV: [UInt8]  // bytes 8..<56 of the client's handshake
}

/// the client's handshake, decrypted with the key of the secret; nil — not ours (another secret, another protocol)
func readHello(_ h: [UInt8], secret: [UInt8]) -> ClientHello? {
    guard h.count == 64 else { return nil }
    let keyIV = Array(h[8..<56])
    let plain = AESCTR(key: sha256(Array(keyIV[0..<32]) + secret), iv: Array(keyIV[32..<48])).update(h)
    let tag = Array(plain[56..<60])
    guard tag == tagAbridged || tag == tagIntermediate || tag == tagPadded else { return nil }
    let idx = Int(Int16(bitPattern: UInt16(plain[60]) | UInt16(plain[61]) << 8))
    return ClientHello(dc: abs(idx), media: idx < 0, tag: tag, keyIV: keyIV)
}

/// our own handshake toward Telegram for that data center and protocol, and the ciphers of the session
func session(for hello: ClientHello, secret: [UInt8]) -> (relayInit: [UInt8], ciphers: Ciphers) {
    var relay = freshInit()
    let enc = AESCTR(key: Array(relay[8..<40]), iv: Array(relay[40..<56]))
    let full = enc.update(relay)
    var tail = hello.tag
    let idx = UInt16(bitPattern: Int16(hello.media ? -hello.dc : hello.dc))
    tail += [UInt8(idx & 0xff), UInt8(idx >> 8)] + randomBytes(2)
    for i in 0..<8 { relay[56 + i] = tail[i] ^ (full[56 + i] ^ relay[56 + i]) }
    // the stream to Telegram goes on after the handshake: `enc` is already past its 64 bytes
    let relayRev = Array(relay[8..<56].reversed())
    let fromTelegram = AESCTR(key: Array(relayRev[0..<32]), iv: Array(relayRev[32..<48]))

    let fromClient = AESCTR(key: sha256(Array(hello.keyIV[0..<32]) + secret), iv: Array(hello.keyIV[32..<48]))
    _ = fromClient.update([UInt8](repeating: 0, count: 64))
    let rev = Array(hello.keyIV.reversed())
    let toClient = AESCTR(key: sha256(Array(rev[0..<32]) + secret), iv: Array(rev[32..<48]))
    return (relay, Ciphers(fromClient: fromClient, toClient: toClient, toTelegram: enc, fromTelegram: fromTelegram))
}

// MARK: - MTProto packets in the stream

/// cuts the client's stream into MTProto transport packets: each goes to the WebSocket as a frame of its own
final class Splitter {
    private let tag: [UInt8]
    private var cipher: [UInt8] = []
    private var plain: [UInt8] = []
    private var broken = false

    init(tag: [UInt8]) { self.tag = tag }

    func split(cipher c: [UInt8], plain p: [UInt8]) -> [[UInt8]] {
        if broken { return [c] }
        cipher += c
        plain += p
        var parts: [[UInt8]] = []
        while let n = nextLength() {
            if n <= 0 {
                // not a packet we know: from now on as it comes
                broken = true
                parts.append(cipher)
                cipher = []
                plain = []
                break
            }
            parts.append(Array(cipher[0..<n]))
            cipher.removeFirst(n)
            plain.removeFirst(n)
        }
        return parts
    }

    private func nextLength() -> Int? {
        guard !plain.isEmpty else { return nil }
        if tag == tagAbridged {
            let first = plain[0]
            var len = 0
            var header = 1
            if first == 0x7f || first == 0xff {
                guard plain.count >= 4 else { return nil }
                len = Int(le32(plain, 0) >> 8) * 4
                header = 4
            } else {
                len = Int(first & 0x7f) * 4
            }
            if len <= 0 { return 0 }
            return plain.count >= header + len ? header + len : nil
        }
        guard plain.count >= 4 else { return nil }
        let len = Int(le32(plain, 0) & 0x7fff_ffff)
        if len <= 0 { return 0 }
        return plain.count >= 4 + len ? 4 + len : nil
    }
}
