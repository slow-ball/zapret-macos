import Foundation

/// A live transport can still lead to a silent upstream. Only count data actually
/// submitted for forwarding. A quiet established session has no deadline.
struct SessionHealth {
    private var firstSend: TimeInterval?
    private var lastBurst: TimeInterval?
    private var bursts = 0
    private var established = false

    mutating func sent(at now: TimeInterval) {
        if established, let lastBurst, now - lastBurst > 20 { received() }
        if firstSend == nil { firstSend = now }
        if let lastBurst, now - lastBurst < 5 { return }
        lastBurst = now
        bursts += 1
    }

    mutating func received() {
        established = true
        firstSend = nil
        lastBurst = nil
        bursts = 0
    }

    func stalled(at now: TimeInterval) -> Bool {
        guard let firstSend, let lastBurst else { return false }
        if !established { return now - firstSend >= 30 }
        // Require ongoing attempts, not just a one-way acknowledgement before idle.
        return bursts >= 3 && lastBurst - firstSend >= 30 && now - lastBurst <= 20 && now - firstSend >= 45
    }
}
