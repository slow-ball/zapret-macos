import Foundation
import ServiceManagement

extension AppModel {
    /// a root command; before the passwordless rule exists (first start after an upgrade)
    /// the project's script runs once with the password dialog and installs it
    @discardableResult
    func privileged(_ args: [String], success: String? = nil) async -> Bool {
        guard !busy, check?.finished != false, deep?.finished != false else { return false }
        lastAction = Date()
        busy = true
        let command = args.first ?? ""
        powerBusy = command == "start" || command == "stop"
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            powerBusy = false
            busy = false
        }
        var r = await Shell.run(args, root: true)
        if r.needsPassword {
            r = await Shell.admin(Shell.script, args)
        }
        let confirmed = await refreshStatus(afterCommand: true)
        if powerBusy {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
            record("\(command) · \(elapsed) ms · exit=\(r.status) · confirmed=\(confirmed) · app=\(appVersion) · service=\(status.version)")
        }
        let unexpectedState = powerBusy && status.running != (command == "start")
        if r.timedOut || (r.ok && (!confirmed || unexpectedState)) {
            let message = r.timedOut ? r.err : L("Не удалось проверить состояние zapret")
            record(message + " · " + (args.first ?? ""))
            show(message)
            return false
        }
        if r.ok {
            if let success { show(success) }
        } else {
            show(r.err.split(separator: "\n").last.map(String.init) ?? L("Не получилось"))
        }
        return r.ok
    }

    func toggle() async {
        if !statusConfirmed { guard await refreshStatus() else { show(L("Нет данных")); return } }
        guard !busy else { return }
        cancelRecovery()
        if status.running {
            guard await privileged(["stop"], success: L("zapret остановлен")) else { return }
        } else {
            guard await privileged(["start"], success: L("zapret запущен")) else { return }
        }
        await checkHealth(force: true)
    }

    func start(_ s: Strategy) async {
        guard !busy else { return }
        cancelRecovery()
        let previous = status.strategy
        guard await privileged(["start", s.name], success: L("Включена \(s.title)")) else {
            if statusConfirmed && status.running && status.strategy == previous && previous != s.name {
                show(L("Не удалось переключиться. Работает прежняя стратегия."))
            }
            return
        }
        await checkHealth(force: true)
    }

    func setScope(_ v: String) async { await privileged(["scope", v]) }
    func setGame(_ v: String) async { await privileged(["game", v]) }
    func setVideoWindow(_ on: Bool) async { await privileged(["video", on ? "window-on" : "window-off"]) }
    func setVideoTCP(_ on: Bool) async { await privileged(["video", on ? "tcp" : "quic"]) }
    func setAutostart(_ on: Bool) async { await privileged(["autostart", on ? "on" : "off"]) }
    func setAutofix(_ on: Bool) async { await privileged(["watchdog", on ? "on" : "off"]) }
    func setAutoupdate(_ on: Bool) async {
        await privileged(["autoupdate", on ? "on" : "off"])
        if on { nextVersionCheck = .distantPast }
    }
    /// zapret works while a VPN is on: only a split-tunnel VPN, where Russian sites go direct, gains
    func setVPNKeep(_ on: Bool) async { await privileged(["vpn", on ? "keep" : "auto"]) }
    /// fresh strategies without a release; turned on, the latest pack comes at once
    func setPacks(_ on: Bool) async {
        await privileged(["pack", on ? "on" : "off"])
        if on { await privileged(["pack", "update"]) }
    }

    func setLoginItem(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            show(L("Не получилось: \(error.localizedDescription)"))
        }
        loginItem = SMAppService.mainApp.status == .enabled
    }
}
