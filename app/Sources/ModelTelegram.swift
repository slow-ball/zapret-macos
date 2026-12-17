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

    /// one click from the menu bar: turns the proxy on if needed, then hands the link to Telegram
    func connectTelegramFully() async {
        if !status.telegram || !status.telegramRunning {
            await setTelegram(true)
            for _ in 0..<10 where !status.telegramRunning {
                try? await Task.sleep(for: .milliseconds(500))
                await refreshStatus()
            }
        }
        if status.telegramRunning { connectTelegram() }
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
