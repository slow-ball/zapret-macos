import SwiftUI
import Charts
import UniformTypeIdentifiers

struct QualityPoint: Codable, Identifiable {
    enum Event: String, Codable { case sample, stall, chrome, network, reported, slowdown }
    let date: Date
    var id: Date { date }
    let event: Event
    let speed, latency: Int?
    let site, video, gateway, voice: Bool?
    var failure: Bool { [site, video, gateway, voice].contains(false) || event == .stall }
    init(
        date: Date = Date(), event: Event = .sample, speed: Int? = nil, latency: Int? = nil, video: String = "unknown", site: Bool? = nil,
        gateway: Health.State = .unknown, voice: Health.State = .unknown
    ) {
        self.date = date
        self.event = event
        self.speed = speed
        self.latency = latency
        self.site = site
        self.video = AppModel.playbackStatus(page: .ok(nil), media: video)
        self.gateway = gateway.isOK ? true : gateway == .fail ? false : nil
        self.voice = voice.isOK ? true : voice == .fail ? false : nil
    }
    static func recent(_ items: [Self], now: Date = Date()) -> [Self] {
        Array(items.filter { now.timeIntervalSince($0.date) >= 0 && now.timeIntervalSince($0.date) < 86400 }.suffix(512))
    }
}

enum ChromePlayback {
    static func possibleStall(_ lines: String) -> DateInterval? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        var stopped: Date?
        var result: DateInterval?
        for line in lines.split(separator: "\n") where line.contains("com.google.Chrome") {
            if line.contains("setting playback state") { stopped = nil; continue }
            guard let range = line.range(of: "playbackRate changed to "),
                let rate = Double(line[range.upperBound...].prefix(while: { $0.isNumber || $0 == "." })), let date = format.date(from: String(line.prefix(23)))
            else { continue }
            if rate == 0 {
                stopped = stopped ?? date
            } else if let start = stopped {
                if date.timeIntervalSince(start) >= 3 { result = DateInterval(start: start, end: date) }
                stopped = nil
            }
        }
        return result
    }
}

extension AppModel {
    func addQuality(_ point: QualityPoint) {
        guard !demo, Snapshot.folder == nil else { return }
        quality = QualityPoint.recent((quality + [point]).sorted { $0.date < $1.date })
        LocalRecord.save(quality, "quality")
    }

    func checkChrome() async {
        guard UserDefaults.standard.bool(forKey: "chromeSignals"), !demo, !economical, status.running, !status.vpn, !offline, !busy,
            Date().timeIntervalSince(chromeCheck) >= 60,
            !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty
        else { return }
        let previous = chromeCheck
        chromeCheck = Date()
        guard previous != .distantPast else { return }
        let generation = videoGeneration
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = [
            "show", "--last", "120s", "--style", "compact", "--predicate",
            #"process == "mediaremoted" AND eventMessage CONTAINS "com.google.Chrome" AND (eventMessage CONTAINS "playbackRate changed" OR eventMessage CONTAINS "setting playback state")"#,
        ]
        let output = await Shell.execute(p, timeout: 4)
        guard output.ok, generation == videoGeneration, !asleep, UserDefaults.standard.bool(forKey: "chromeSignals"),
            let pause = ChromePlayback.possibleStall(output.out), pause.end > previous
        else { return }
        addQuality(QualityPoint(date: pause.start, event: .chrome))
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss.SSS"
        let stable = max(lastStrategyChange, networkChangedAt ?? .distantPast) < pause.start
        let context = stable ? videoContext : "context changed"
        PlaybackLog.write(
            L("Chrome · возможная остановка воспроизведения") + " · " + time.string(from: pause.start)
                + String(format: " · %.2fs · ", pause.duration) + context)
        if stable && Date().timeIntervalSince(pause.end) < 15 { inspectStall() }
    }

    func exportQuality() async throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "zapret-report.zip"
        guard await panel.begin() == .OK, let url = panel.url else { return }
        if diagnostics.isEmpty && !diagRunning && !busy && !demo { await runDiagnostics() }
        try await writeQuality(to: url)
    }

    func writeQuality(to url: URL) async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = tmp.appendingPathComponent("zapret")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmp) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(QualityPoint.recent(quality)).write(to: folder.appendingPathComponent("quality.json"))
        // Only fixed keys and typed flags. Never include log lines, user labels or diagnostic details.
        let flags: [String: Bool] = [
            "confirmed": statusConfirmed, "running": statusConfirmed && status.running, "vpn": status.vpn, "adaptive": current?.isAdaptive == true,
            "autofix": status.autofix, "updates": status.autoupdate, "ipv6": status.ipv6, "online": !offline,
        ]
        try encoder.encode(flags).write(to: folder.appendingPathComponent("settings.json"))
        let report = diagnostics.enumerated().flatMap { section, group in
            group.items.enumerated().map { index, item in
                "\(section+1).\(index+1) \(String(describing:item.kind))"
            }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        try (["zapret " + version, "macOS " + ProcessInfo.processInfo.operatingSystemVersionString] + report).joined(separator: "\n").write(
            to: folder.appendingPathComponent("diagnostics.txt"), atomically: true, encoding: .utf8)
        let archive = tmp.appendingPathComponent("report.zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", folder.path, archive.path]
        guard (await Shell.execute(p, timeout: 10)).ok else { throw CocoaError(.fileWriteUnknown) }
        try Data(contentsOf: archive).write(to: url, options: .atomic)
    }
}

struct QualityCard: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = false
    @State private var latency = false
    @State private var exporting = false
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 14)
                            Text("Связь за сутки").font(.headline)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button("Отчёт ZIP") {
                        exporting = true
                        Task {
                            defer { exporting = false }
                            do { try await model.exportQuality() } catch { model.show(L("Не удалось создать копию")) }
                        }
                    }.disabled(exporting)
                }
                if expanded {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        let points = QualityPoint.recent(model.quality, now: context.date)
                        VStack(alignment: .leading) {
                            Picker("YouTube", selection: $latency) {
                                Text("Скорость, КБ/с").tag(false)
                                Text("Отклик, мс").tag(true)
                            }.pickerStyle(.segmented).frame(maxWidth: 350)
                            Chart(points) { point in
                                if let value = latency ? point.latency : point.speed {
                                    PointMark(x: .value("Time", point.date), y: .value("YouTube", value)).foregroundStyle(Theme.glow)
                                }
                                if point.failure { RuleMark(x: .value("Time", point.date)).foregroundStyle(Color.red.opacity(0.55)) }
                            }.chartXScale(domain: context.date.addingTimeInterval(-86400)...context.date).frame(height: 125)
                            Text("Точки — загрузка страницы YouTube. Красные линии — сбои проверок сервисов.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
