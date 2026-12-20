import AppKit
import Carbon
import UserNotifications

/// zapret://toggle, zapret://start, zapret://stop, zapret://check — for the widget, Shortcuts and
/// anything else. The actions are listed in docs/shortcuts.md
enum URLCommand {
    /// zapret://check?site=…, zapret://page/… — the host names the action, the query its arguments
    static func parse(_ url: URL) -> (action: String, query: [String: String])? {
        guard url.scheme?.lowercased() == "zapret", let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            if let v = item.value, !v.isEmpty { query[item.name] = v }
        }
        return (host, query)
    }
}

enum AppTheme: String {
    case system, light, dark
    @MainActor func apply() {
        guard Snapshot.folder == nil else { return }
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// opened by the user, not by the login item at startup
    private var openedByUser = true

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        openedByUser = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem
    }

    /// opened from Finder, Launchpad or Spotlight: show the window, like any app. At login only the icon
    private func showWindowSoon() {
        guard Snapshot.folder == nil else { return }
        // the menu bar icon hands over the way to open the window once it appears
        Task { @MainActor in
            for _ in 0..<20 {
                if let open = AppModel.shared.openMainWindow { open(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// opening the app again while it runs (Finder, Dock) brings the window back
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindowSoon() }
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        (AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "") ?? .system).apply()
        if openedByUser { showWindowSoon() }
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        Notifier.setUp(delegate: self)
        HotKey.shared.update()
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s) else { return }
        Task { @MainActor in
            let model = AppModel.shared
            guard let cmd = URLCommand.parse(url) else { return }
            switch cmd.action {
            case "toggle": await model.toggle()
            case "on", "start": if !model.status.running { await model.toggle() }
            case "off", "stop": if model.status.running { await model.toggle() }
            case "adaptive": await model.start(Strategy.adaptive)
            case "refresh":
                await model.refreshStatus()
                await model.recheckServices()
            case "check":
                model.openMainWindow?()
                await model.runCheck()
            case "page", "open":
                model.openMainWindow?()
                let name = cmd.query["page"] ?? cmd.query["name"] ?? ""
                if let page = Page(rawValue: name) { NotificationCenter.default.post(name: .openPage, object: page.rawValue) }
            case "site":
                if let s = cmd.query["site"] ?? cmd.query["url"] {
                    model.openMainWindow?()
                    NotificationCenter.default.post(name: .openPage, object: Page.sites.rawValue)
                    await model.checkSite(s)
                }
            case "scope":
                if let m = cmd.query["mode"], ["all", "smart", "lists"].contains(m) { await model.setScope(m) }
            case "game":
                if let m = cmd.query["mode"], ["off", "tcp", "udp", "all"].contains(m) { await model.setGame(m) }
            case "vpn":
                if let m = cmd.query["mode"] { await model.setVPNKeep(m == "keep") }
            case "telegram": await model.connectTelegramFully()
            case "update": await model.update()
            default: break
            }
        }
    }

    // notifications: show them while the app is in front too, and handle their buttons
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completion([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completion: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        Task { @MainActor in
            let model = AppModel.shared
            switch action {
            case Notifier.start: if !model.status.running { await model.toggle() }
            case Notifier.check: await model.runCheck()
            case Notifier.update: await model.update()
            default: break
            }
            completion()
        }
    }
}

enum Notifier {
    static let start = "start", check = "check", update = "update"

    /// notifications need a real app bundle: a bare binary (development) would crash
    static var available: Bool { Bundle.main.bundleIdentifier != nil }

    static func setUp(delegate: UNUserNotificationCenterDelegate) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: "stopped", actions: [UNNotificationAction(identifier: start, title: L("Включить"))],
                intentIdentifiers: []),
            UNNotificationCategory(
                identifier: "broken", actions: [UNNotificationAction(identifier: check, title: L("Подобрать стратегию"))],
                intentIdentifiers: []),
            UNNotificationCategory(
                identifier: "update", actions: [UNNotificationAction(identifier: update, title: L("Обновить"))],
                intentIdentifiers: []),
        ])
    }

    static func send(_ title: String, _ body: String, category: String? = nil) {
        guard Snapshot.folder == nil, available else { return }
        if let category {
            let key = ["stopped", "broken"].contains(category) ? "outages" : category
            if UserDefaults.standard.object(forKey: "notify." + key) as? Bool == false { return }
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let category { content.categoryIdentifier = category }
        let center = UNUserNotificationCenter.current()
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { center.add(request) }
                }
            case .authorized, .provisional: center.add(request)
            default: break
            }
        }
    }
}

/// ⌃⌥Z switches zapret on and off from anywhere. Carbon hot keys need no accessibility permission
final class HotKey {
    static let shared = HotKey()
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "hotkey") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hotkey"); shared.update() }
    }

    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    func update() {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard HotKey.enabled else { return }
        if !handlerInstalled {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, _ in
                    Task { @MainActor in await AppModel.shared.toggle() }
                    return noErr
                }, 1, &type, nil, nil)
            handlerInstalled = true
        }
        RegisterEventHotKey(
            UInt32(kVK_ANSI_Z), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x7A617074, id: 1),
            GetApplicationEventTarget(), 0, &ref)
    }
}
