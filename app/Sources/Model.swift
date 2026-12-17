import AppKit
import IOKit.ps
import Foundation
import Network
import Observation
import ServiceManagement
import WidgetKit

@Observable @MainActor
final class AppModel {
    static let shared = AppModel()

    // MARK: Application

    var status = Status()
    var events = LocalRecord.load("events", as: Activity.self)
    var measurements = LocalRecord.load("checks", as: Measurement.self)
    var busy = false
    var toast: String?
    var loginItem = SMAppService.mainApp.status == .enabled
    /// screenshots for the README: a fixed state, no polling (Snapshot, ZAPRET_DEMO=1)
    var demo = false
    /// set by the menu bar icon, the one view that always exists: opens the main window
    var openMainWindow: (() -> Void)?
    private var toastTask: Task<Void, Never>?
    var installed: Bool { Shell.installed }

    // MARK: Service checks

    var networkRevision = 0
    var networkChangedAt: Date?
    var sleepAt: Date?
    var wakeAt: Date?
    var pageOutcome: PageOutcome?
    var youtube = Health.State.unknown
    var discord = Health.State.unknown
    var voice = Health.State.unknown
    var playbackTest: Task<Void, Never>?
    var longProbe: Task<String, Never>?
    var mediaEvidence: Measurement?
    var videoTask: Task<Void, Never>?
    var videoGeneration = 0
    var lastHealth = Date.distantPast
    var telegramBusy = false
    var telegramCheck = Health.State.unknown

    // MARK: Strategies

    var strategies: [Strategy] = []
    var found: [FoundSite] = []
    var ladderLive = LadderLive()
    var favorites = Set(UserDefaults.standard.stringArray(forKey: "favoriteStrategies") ?? []) {
        didSet { UserDefaults.standard.set(Array(favorites), forKey: "favoriteStrategies") }
    }
    var check: CheckRun?
    var learning = false
    /// the running long commands, for their «Отменить» buttons
    var checkJob: Shell.Job?
    var deepJob: Shell.Job?
    var learnJob: Shell.Job?
    var deep: DeepRun?
    /// the user's own strategies (custom): a name and one line of the engine's options
    var custom: [CustomStrategy] = []
    /// the report of the last strategy search, for the sheet of the check
    var checkReport: String?
    /// the running strategy. from the list when it is loaded; from the status alone otherwise: the
    /// menu bar panel and the hero must not show a dash while the list is on its way
    var current: Strategy? {
        guard !status.strategy.isEmpty else { return nil }
        return strategies.first { $0.name == status.strategy } ?? Strategy(name: status.strategy)
    }

    // MARK: Sites, DNS and diagnostics

    var siteChecking = false
    var siteResult: SiteResult?
    var mySites: [String] = []
    var myExclusions: [String] = []
    var listsChanged = false
    /// site → why it doesn't open (sites-check of the script); empty until checked
    var siteReasons: [String: String] = [:]
    var sitesChecking = false
    /// the DNS for services closed to Russia whose profile is installed, or empty for system DNS
    var dns = ""
    var previousDNS: String? = UserDefaults.standard.string(forKey: "previousDNS")
    /// chosen, macOS waits for the user to confirm the profile in System Settings
    var dnsPending: String?
    var dnsProbe = Health.State.unknown
    var diagnostics: [DiagSection] = []
    var diagRunning = false
    var diagError: String?

    // MARK: Installation and updates

    var installing = false
    var installError: String?
    var remoteVersion: String?
    var checkingUpdates = false
    var integrity = Integrity.Result.checking
    var integrityNotified: String?
    /// the changes of the installed version, shown once after an update
    var whatsNew: String?
    /// an update is offered when either part of zapret is behind the release: the app bundle and the
    /// scripts of the project are replaced separately, and one of them may be newer than the other
    var updateAvailable: Bool {
        guard let r = remoteVersion else { return false }
        let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return [mine, status.version]
            .filter { !$0.isEmpty }
            .contains { r.compare($0, options: .numeric) == .orderedDescending }
    }

    // MARK: Monitoring

    var asleep = false
    var offline: Bool { previousPath?.status == .unsatisfied }
    private var statusRequest: Task<Void, Never>?
    private var pollingClients = Set<String>()
    private var stoppedSince: Date?
    private var stoppedNotified = false
    private var previousPath: NWPath?
    private let networkMonitor = NWPathMonitor()
    private var recoveryTask: Task<Void, Never>?
    private var recoveryGeneration = 0
    private var poller: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    /// changes right after our own actions are not news
    var lastAction = Date.distantPast
    private var youtubeFails = 0
    private var notifiedVersion: String?
    private var watchdogFresh: Bool {
        guard status.autofix, youtube.isOK, discord.isOK, voice.isOK else { return false }
        let url = URL(fileURLWithPath: Shell.script).deletingLastPathComponent().appendingPathComponent("watchdog-health")
        guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return false }
        return Date().timeIntervalSince(date) < 120 && Date().timeIntervalSince(lastHealth) < (economical ? 1920 : 720)
    }
    var economical: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
            return false
        }
        return source as String == "Battery Power"
    }

    // MARK: Lifecycle

    init(background: Bool = true) {
        guard background else { return }
        Task {
            await refreshStatus()
            guard Snapshot.folder == nil else { return }
            if !demo && !status.project.isEmpty {
                do { try finishInterruptedRestore() } catch { show(error.localizedDescription) }
            }
            await refresh()
            await repairAfterSystemUpdate()
            showWhatsNewOnce()
            await checkIntegrity()
        }
        if Snapshot.folder == nil {
            startMonitor()
            networkMonitor.pathUpdateHandler = { [weak self] path in
                Task { @MainActor in
                    guard let self else { return }
                    let previous = self.previousPath
                    self.previousPath = path
                    if let previous, NetworkSignature(previous) != NetworkSignature(path) {
                        self.networkChanged()
                        if path.status == .satisfied { self.scheduleRecovery() }
                    }
                }
            }
            networkMonitor.start(queue: DispatchQueue(label: "zapret.network"))
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    AppModel.shared.asleep = true
                    AppModel.shared.recoveryTask?.cancel()
                    AppModel.shared.sleepAt = Date()
                    AppModel.shared.networkChanged()
                }
            }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    AppModel.shared.wakeAt = Date()
                    AppModel.shared.asleep = false; AppModel.shared.scheduleRecovery()
                }
            }
        }
    }

    func refresh() async {
        await refreshStatus()
        await refreshStrategies()
        await refreshFound()
        await refreshCustom()
        await checkHealth(force: true)
        await fetchRemoteVersion()
    }

    func refreshStatus() async {
        guard installed, !demo, !asleep else { return }
        if let request = statusRequest { await request.value; return }
        let request = Task {
            defer { statusRequest = nil }
            let r = await Shell.run(["status", "--json"])
            if let s = try? JSONDecoder().decode(Status.self, from: Data(r.out.utf8)), s != status {
                notifyChanges(from: status, to: s)
                status = s
                updateWidget()
            }
        }
        statusRequest = request
        await request.value
    }

    // MARK: Network recovery and polling

    func cancelRecovery() {
        recoveryGeneration += 1
        recoveryTask?.cancel()
    }

    func scheduleRecovery() {
        recoveryGeneration += 1
        let generation = recoveryGeneration
        recoveryTask?.cancel()
        recoveryTask = Task {
            for delay in Self.retryDelays {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !asleep, generation == recoveryGeneration, !busy, check?.finished != false, deep?.finished != false else { return }
                guard networkMonitor.currentPath.status == .satisfied else { continue }
                await refreshStatus()
                guard installed, status.running, !status.vpn, generation == recoveryGeneration else { return }
                guard await Health.internetReady() else { continue }
                guard !Task.isCancelled, generation == recoveryGeneration else { return }
                await checkHealth(force: true)
                guard !Task.isCancelled, !busy, !asleep, status.running, !status.vpn, status.autofix, current?.isAdaptive == true,
                    check?.finished != false, deep?.finished != false, generation == recoveryGeneration, youtube == .fail, discord == .fail
                else { return }
                _ = await Shell.run(["repair", "--net", "--json"], root: true)
                await refreshStatus()
                await checkHealth(force: true)
                return
            }
        }
    }

    /// in the background, while the app runs: notices what happened without the user and tells about it
    private func startMonitor() {
        monitor = Task { [weak self] in
            var updateDue = Date().addingTimeInterval(21600)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.economical == true ? 60 : 20))
                guard let self, !Task.isCancelled else { return }
                if self.asleep { continue }
                if self.poller == nil { await self.refreshStatus() }
                if !self.status.running, let stopped = self.stoppedSince, !self.stoppedNotified, !self.status.vpn, self.check?.finished != false,
                    Date().timeIntervalSince(stopped) > 60
                {
                    self.stoppedNotified = true
                    Notifier.send(L("zapret остановлен"), L("YouTube и Discord снова могут тормозить."), category: "stopped")
                }
                // the widget's container may appear after the app started
                self.updateWidget()
                // every 10 minutes: does YouTube still open?
                if !self.offline, Date().timeIntervalSince(self.lastHealth) > (self.economical ? 1800 : 600), self.status.running, !self.status.vpn,
                    !self.watchdogFresh,
                    self.check?.finished != false
                {
                    await self.checkHealth(force: true)
                    self.youtubeFails = self.youtube == .fail ? self.youtubeFails + 1 : 0
                    if self.youtubeFails == 2 {
                        let title = self.current?.title ?? ""
                        Notifier.send(L("YouTube не открывается"), L("Стратегия «\(title)» перестала работать."), category: "broken")
                    }
                }
                // every 6 hours: a new version?
                if !self.offline, Date() >= updateDue {
                    updateDue = Date().addingTimeInterval(21600)
                    await self.fetchRemoteVersion()
                    if self.updateAvailable, let v = self.remoteVersion, v != self.notifiedVersion {
                        self.notifiedVersion = v
                        Notifier.send(L("Доступна версия \(v)"), L("Свежие стратегии и исправления."), category: "update")
                    }
                }
            }
        }
    }

    private func notifyChanges(from old: Status, to new: Status) {
        guard !old.version.isEmpty else { return }
        if old.vpn != new.vpn { networkChanged(); if !new.vpn { scheduleRecovery() } }
        if old.strategy != new.strategy || old.running != new.running || old.pack != new.pack {
            invalidatePlayback()
            if new.running { Task { await self.checkHealth() } }
        }
        if new.running { stoppedSince = nil; stoppedNotified = false }
        if old.pack != new.pack, !new.pack.isEmpty { record(L("Стратегии обновлены") + " · " + new.pack) }
        if old.telegramRunning != new.telegramRunning { record(new.telegramRunning ? L("Прокси Telegram запущен") : L("Прокси Telegram остановлен")) }
        guard check?.finished != false else { return }
        if !old.running && new.running { record(L("zapret запущен")) }
        // a VPN that takes the whole traffic leaves zapret waiting: not news
        if old.running && !new.running && !new.vpn {
            record(L("zapret остановлен"))
            if Date().timeIntervalSince(lastAction) > 15 && !busy { stoppedSince = Date() }
        } else if new.running, old.strategy != new.strategy, !old.strategy.isEmpty {
            // autofix picked another one
            let title = Strategy(name: new.strategy).title
            record(L("Стратегия сменилась") + " · " + title)
        }
        if old.version != new.version {
            Notifier.send(L("zapret обновлён"), L("Версия \(new.version)."))
        }
        // the background search of smart mode gave sites strategies of their own
        if new.sites > old.sites, !learning {
            record(L("Умный режим подобрал стратегии"))
            Task { await refreshFound() }
        }
    }

    /// keeps the status fresh while something is on screen
    func startPolling(_ client: String) {
        pollingClients.insert(client)
        guard poller == nil else { return }
        poller = Task { [weak self] in
            while !Task.isCancelled {
                if self?.asleep == false { await self?.refreshStatus() }
                try? await Task.sleep(for: .seconds(self?.economical == true ? 8 : 3))
            }
        }
    }

    func stopPolling(_ client: String) {
        pollingClients.remove(client)
        guard pollingClients.isEmpty else { return }
        poller?.cancel()
        poller = nil
    }

    // MARK: Widget

    private var widgetData: Data?

    /// the widget is sandboxed: the app writes what it shows straight into its container
    func updateWidget() {
        guard videoTask == nil, check?.finished != false, deep?.finished != false else { return }
        let dir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Containers/com.zapret-macos.app.widget/Data/Library/Application Support")
        guard FileManager.default.fileExists(atPath: dir.deletingLastPathComponent().path) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if status.running && !status.vpn && !offline && lastHealth == .distantPast && youtube != .unknown { return }
        let video = Self.playbackStatus(page: youtube, media: mediaState)
        let info: [String: Any] = [
            "running": status.running, "strategy": status.strategy, "engine": status.engine,
            "youtube": video.map { $0 as Any } ?? NSNull(),
            "voice": voice == .unknown || voice == .checking ? NSNull() : voice.isOK as Any,
            "discord": discord == .unknown || discord == .checking ? NSNull() : discord.isOK as Any,
        ]
        // reload only on changes: WidgetKit gives each widget a limited budget of reloads
        if let data = try? JSONSerialization.data(withJSONObject: info, options: .sortedKeys), data != widgetData {
            do { try data.write(to: dir.appendingPathComponent("status.json"), options: .atomic) } catch { return }
            widgetData = data
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: Activity and notifications

    func record(_ text: String) {
        guard !demo, Snapshot.folder == nil else { return }
        events = Array(([Activity(text: text)] + events).prefix(100))
        LocalRecord.save(events, "events")
    }
    func capture(_ run: CheckRun) {
        guard !demo, !run.cancelled, run.error == nil || !run.results.isEmpty else { return }
        let batch = run.results.map { Measurement(result: $0, excluded: run.excluded) }
        measurements = Array((batch + measurements).prefix(200))
        LocalRecord.save(measurements, "checks")
        if status.running, !status.vpn, let match = batch.last(where: { $0.result.name == status.strategy }) {
            mediaEvidence = match
        }
        record(L("Проверено стратегий") + " · " + String(batch.count))
    }

    func show(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { toast = nil }
        }
    }
}
