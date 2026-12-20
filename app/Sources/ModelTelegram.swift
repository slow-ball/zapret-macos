import AppKit

extension AppModel {
    /// the whole path: a handshake like Telegram Desktop's through the proxy, an answer from Telegram
    func testTelegram() async {
        telegramCheck = .checking
        let r = await Shell.run(["telegram", "test"])
        telegramCheck = r.ok ? .ok(nil) : .fail
    }

    func setTelegram(_ on: Bool) async {
        telegramBusy = true
        await privileged(["telegram", on ? "on" : "off"], success: on ? L("Прокси для Telegram включён") : L("Прокси для Telegram выключен"))
        telegramBusy = false
    }

    /// the proxy runs but doesn't reach Telegram: a fresh list of relays, the proxy from scratch
    func restartTelegram() async {
        telegramBusy = true
        await privileged(["telegram", "restart"], success: L("Прокси для Telegram перезапущен"))
        telegramBusy = false
    }

    private static let clients = ["ru.keepcoder.Telegram", "org.telegram.desktop", "org.telegram.desktop.beta", "org.telegram.Telegram"]
    static var runningTelegram: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            clients.contains($0.bundleIdentifier ?? "") && !$0.isTerminated
        }
    }

    var shouldOpenTelegram: Bool {
        status.telegramRunning && (status.telegramConnected || !telegramClientRunning)
    }

    func openTelegram() {
        let ws = NSWorkspace.shared
        let preferred = ws.urlForApplication(toOpen: URL(string: "tg://")!)
        let handler = preferred.flatMap { Self.clients.contains(Bundle(url: $0)?.bundleIdentifier ?? "") ? $0 : nil }
        guard let app = Self.runningTelegram?.bundleURL ?? handler ?? Self.clients.lazy.compactMap({ ws.urlForApplication(withBundleIdentifier: $0) }).first
        else {
            show(L("Telegram не найден"))
            return
        }
        ws.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { Task { @MainActor in self.show(error.localizedDescription) } }
        }
    }

    /// Opening a closed client must never send a proxy setup URL.
    func connectTelegramFully() async {
        if status.telegramRunning && (shouldOpenTelegram || Self.runningTelegram == nil) { openTelegram(); return }
        if !status.telegram || !status.telegramRunning {
            await setTelegram(true)
            for _ in 0..<10 where !status.telegramRunning {
                try? await Task.sleep(for: .milliseconds(500))
                await refreshStatus()
            }
        }
        if status.telegramRunning && !status.telegramConnected { connectTelegram() }
    }

    /// Telegram Desktop adds the proxy itself from this link
    func connectTelegram() {
        guard let url = URL(string: status.telegramLink), !status.telegramLink.isEmpty else { return }
        NSWorkspace.shared.open(url)
    }

    func copyTelegramLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(status.telegramLink, forType: .string)
        show(L("Ссылка скопирована"))
    }
}
