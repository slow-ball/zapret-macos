import Foundation

/// Only user configuration. Local secrets, connections, logs and network history stay on this Mac.
struct PortableSettings: Codable {
    static let switches = ["notify.outages", "notify.recovery", "notify.updates", "pairedChecks", "chromeSignals"]
    let theme: String
    let preferences: [String: Bool]
    let strategy, scope, game, dns: String
    let videoWindow, videoQuic, vpnKeep, telegram, packOn, autostart, autofix, autoupdate, login: Bool
    let custom: [CustomStrategy]

    var valid: Bool {
        AppTheme(rawValue: theme) != nil && Set(preferences.keys) == Set(Self.switches)
            && ["all", "smart", "lists"].contains(scope) && ["off", "tcp", "udp", "all"].contains(game)
            && (dns.isEmpty || DNSProvider(rawValue: dns) != nil)
            && strategy.count <= 512 && !strategy.hasPrefix("-") && strategy.rangeOfCharacter(from: .controlCharacters) == nil
            && custom.count <= 256 && Set(custom.map(\.name)).count == custom.count
            && custom.allSatisfy {
                !$0.name.isEmpty && !$0.options.isEmpty && $0.name.count <= 512 && $0.options.utf8.count <= 16384
                    && !$0.name.hasPrefix("-") && !$0.name.contains("|")
                    && ($0.name + $0.options).rangeOfCharacter(from: .controlCharacters) == nil
            }
    }

    init(status s: Status, dns: String, custom: [CustomStrategy], login: Bool, defaults: UserDefaults = .standard) {
        theme = defaults.string(forKey: "appTheme") ?? "system"
        preferences = Dictionary(
            uniqueKeysWithValues: Self.switches.map { key in
                (key, defaults.object(forKey: key) as? Bool ?? key.hasPrefix("notify."))
            })
        strategy = s.strategy; scope = s.scope; game = s.game; self.dns = dns
        videoWindow = s.videoWindow; videoQuic = s.videoQuic; vpnKeep = s.vpnKeep; telegram = s.telegram
        packOn = s.packOn; autostart = s.autostart; autofix = s.autofix; autoupdate = s.autoupdate
        self.login = login; self.custom = custom
    }

    func changes(from s: Status) -> [[String]] {
        var result = [[String]]()
        if scope != s.scope { result.append(["scope", scope]) }
        if game != s.game { result.append(["game", game]) }
        if videoWindow != s.videoWindow { result.append(["video", videoWindow ? "window-on" : "window-off"]) }
        if videoQuic != s.videoQuic { result.append(["video", videoQuic ? "quic" : "tcp"]) }
        if vpnKeep != s.vpnKeep { result.append(["vpn", vpnKeep ? "keep" : "auto"]) }
        for (command, value, old) in [
            ("pack", packOn, s.packOn), ("autostart", autostart, s.autostart), ("watchdog", autofix, s.autofix), ("autoupdate", autoupdate, s.autoupdate),
            ("telegram", telegram, s.telegram),
        ] where value != old {
            result.append([command, value ? "on" : "off"])
        }
        return result
    }
}

extension AppModel {
    func importPreferences(_ copy: PreferencesCopy) async throws {
        guard !busy, check?.finished != false, deep?.finished != false else { throw CocoaError(.userCancelled) }
        guard let config = copy.portable else { try restorePreferences(copy); return }
        guard config.valid, await refreshStatus() else { throw CocoaError(.fileReadCorruptFile) }
        await refreshStrategies()
        let names = Set(strategies.map(\.name) + config.custom.map(\.name) + [Strategy.adaptive.name, ""])
        guard names.contains(config.strategy) else { throw CocoaError(.fileNoSuchFile) }
        for entry in config.custom where !custom.contains(entry) {
            if let error = await checkCustom(entry.options) { throw NSError(domain: "zapret.import", code: 1, userInfo: [NSLocalizedDescriptionKey: error]) }
        }
        try restorePreferences(copy)
        for entry in config.custom where !custom.contains(entry) {
            if let error = await addCustom(name: entry.name, options: entry.options) {
                throw NSError(domain: "zapret.import", code: 2, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        for args in config.changes(from: status) {
            guard await privileged(args) else { throw CocoaError(.fileWriteUnknown) }
        }
        let name = config.strategy.isEmpty ? status.strategy : config.strategy
        if status.running {
            guard await privileged(["start", name]) else { throw CocoaError(.fileWriteUnknown) }
            listsChanged = false
        } else if !name.isEmpty && name != status.strategy {
            guard await privileged(["start", "--select-only", name]) else { throw CocoaError(.fileWriteUnknown) }
        }
        let defaults = UserDefaults.standard
        defaults.set(config.theme, forKey: "appTheme")
        AppTheme(rawValue: config.theme)?.apply()
        for (key, value) in config.preferences { defaults.set(value, forKey: key) }
        if config.login != loginItem { setLoginItem(config.login) }
        if config.dns != dns { await setDNS(config.dns) }
        guard config.login == loginItem, config.dns == dns else { throw CocoaError(.fileWriteUnknown) }
        await refreshStrategies()
    }
}
