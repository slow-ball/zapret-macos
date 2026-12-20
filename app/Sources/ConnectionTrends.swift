import Foundation

struct ConnectionTrend {
    private var speeds: [Int] = []
    private var previous = Date.distantPast
    private var warning = false
    mutating func record(_ rate: Int, at date: Date = Date()) -> Bool {
        guard rate > 0, date.timeIntervalSince(previous) >= 20 else { return false }
        if date.timeIntervalSince(previous) > 3600 { self = Self() }
        previous = date
        speeds = Array((speeds + [rate]).suffix(6))
        guard speeds.count == 6 else { return false }
        let normal = speeds.prefix(3).sorted()[1]
        let recent = speeds.suffix(3)
        if warning { if recent.first! <= recent.last! { warning = false }; return false }
        warning = normal >= 250 && recent.last! < normal / 2 && zip(recent, recent.dropFirst()).allSatisfy { $0 > $1 }
        return warning
    }
}

struct BufferTrend {
    private var peak = 0.0
    private var previous = 0.0
    private var falling = 0
    mutating func record(_ seconds: Double, playing: Bool) -> Bool {
        guard playing, seconds.isFinite, seconds >= 0 else { self = Self(); return false }
        if seconds > previous + 0.1 { peak = seconds; falling = 0 }
        if previous > seconds + 0.1 { falling += 1 }
        previous = seconds
        if peak >= 8 && falling >= 6 && seconds < 4 { peak = 0; falling = 0; return true }
        return false
    }
}

extension AppModel {
    func inspectVPN() async {
        guard status.vpn, !status.vpnKeep, !offline, !asleep, !busy, !demo, !vpnNotified, Snapshot.folder == nil,
            lastHealthyServices.timeIntervalSinceNow > -3600, vpnProbe == nil
        else { return }
        let revision = networkRevision
        vpnProbe = Task {
            defer { vpnProbe = nil }
            for delay in [5, 10] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard revision == networkRevision, status.vpn, !status.vpnKeep, !offline, !asleep, !busy,
                    await Health.internetReady(), (await Shell.run(["vpn", "routes"])).ok
                else { return }
                async let youtube = Health.youtube()
                async let discord = Health.discord()
                let (page, chat) = await (youtube, discord)
                guard page.0 == .fail && chat == .fail else { return }
            }
            guard !Task.isCancelled, revision == networkRevision, status.vpn, !status.vpnKeep, !offline, !asleep, !busy else { return }
            vpnNotified = true
            Notifier.send(L("Возможен конфликт с VPN"), L("YouTube и Discord недоступны через VPN. Проверьте маршрутизацию VPN."), category: "outages")
        }
    }
}
