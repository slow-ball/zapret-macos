import AppKit

enum DNSProvider: String, CaseIterable {
    case webshift, dnsai, magicdns, malw, geodema

    var name: String {
        switch self {
        case .webshift: "WebShift DNS"
        case .dnsai: "DNS-AI"
        case .magicdns: "MagicDNS"
        case .malw: "Malw.link"
        case .geodema: "Geodema DNS"
        }
    }
}

/// The DNS for neural networks
extension AppModel {
    func refreshDNS() async {
        guard installed, !demo else { return }
        struct S: Decodable { let dns: String }
        let r = await Shell.run(["dns", "status", "--json"], root: true)
        if let s = try? JSONDecoder().decode(S.self, from: Data(r.out.utf8)), s.dns != dns {
            dns = s.dns
            dnsProbe = .unknown
        }
    }

    /// another DNS: zapret prepares its profile and opens System Settings, where the user installs it;
    /// meanwhile the app waits for it (up to three minutes)
    func setDNS(_ id: String) async {
        guard id != dns, dnsPending == nil else { return }
        let original = dns
        if id.isEmpty {
            dnsPending = nil
            guard await privileged(["dns", "off"], success: L("DNS: системный")) else { return }
            await refreshDNS()
            if dns.isEmpty { rememberDNS(original) }
            return
        }
        dnsPending = id
        guard await privileged(["dns", id]) else { dnsPending = nil; return }
        for _ in 0..<60 where dnsPending == id {
            await refreshDNS()
            if dns == id {
                rememberDNS(original)
                dnsPending = nil
                show(L("DNS включён"))
                await testDNS()
                await checkHealth(force: true)
                return
            }
            try? await Task.sleep(for: .seconds(3))
        }
        if dnsPending == id { dnsPending = nil }
    }

    func testDNS(retry: Bool = false) async {
        guard installed, !demo, !dns.isEmpty, dnsProbe != .checking else { return }
        guard retry || dnsProbe == .unknown else { return }
        let provider = dns
        dnsProbe = .checking
        let result = await Shell.run(["dns", "probe", provider])
        guard dns == provider else { return }
        dnsProbe = result.ok ? .ok(nil) : .fail
    }

    var dnsProbeTitle: String {
        switch dnsProbe {
        case .unknown: L("Профиль DNS установлен")
        case .checking: L("Проверяется ответ DNS")
        case .ok: L("Резолвер отвечает")
        case .fail: L("Резолвер не ответил")
        }
    }

    private func rememberDNS(_ id: String) {
        previousDNS = id
        UserDefaults.standard.set(id, forKey: "previousDNS")
    }

    var canRestoreDNS: Bool { previousDNS != nil && previousDNS != dns && dnsPending == nil }

    func restoreDNS() async {
        if let previousDNS { await setDNS(previousDNS) }
    }

    func openProfiles() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension")!)
    }
}
