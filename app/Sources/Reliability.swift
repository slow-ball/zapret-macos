import Foundation
import Network

enum StallHint {
    case decoding, network, videoPath, emptyBuffer, unclear

    static func classify(online: Bool, endpoint: String, decoding: Bool = false, empty: Bool = false) -> Self {
        if decoding { return .decoding }
        if !endpoint.hasPrefix("HTTP 204 ") { return online ? .videoPath : .network }
        return empty ? .emptyBuffer : .unclear
    }

    var label: String {
        switch self {
        case .decoding: L("Возможен сбой декодирования видео")
        case .network: L("Обе сетевые проверки не прошли")
        case .videoPath: L("Не прошла проверка Googlevideo")
        case .emptyBuffer: L("Буфер видео опустел")
        case .unclear: L("Причина паузы не определена")
        }
    }
}

enum PageOutcome: Equatable {
    case available, short, limited, failed
    static func classify(_ code: Int, bytes: Int) -> Self {
        if code == 429 { return .limited }
        guard code == 200 else { return .failed }
        return bytes >= 300_000 ? .available : .short
    }
}

struct NetworkSignature: Equatable {
    let connected: Bool
    let interfaces: [String]
    let gateways: [String]
    init(_ path: NWPath) {
        connected = path.status == .satisfied
        interfaces = path.availableInterfaces.filter { $0.name != "utun50" && path.usesInterfaceType($0.type) }.map(\.name).sorted()
        gateways = path.gateways.map { String(describing: $0) }.sorted()
    }
}

extension AppModel {
    static let retryDelays = [2, 4, 8, 15, 20]
    func networkChanged() {
        chromeCheck = .distantPast
        if status.running { addQuality(QualityPoint(event: .network)) }
        connectionTrend = ConnectionTrend()
        vpnProbe?.cancel()
        networkRevision += 1
        networkChangedAt = Date()
        checkJob?.cancel()
        deepJob?.cancel()
        invalidatePlayback()
        youtube = .unknown
        voice = .unknown
        discord = .unknown
        if !demo { updateWidget() }
    }

    var playbackText: String {
        if offline { return L("Нет подключения к сети") }
        if probingPlayback { return L("Проверяю видео…") }
        if pageOutcome == .limited { return L("Слишком много запросов") }
        if youtube.isOK {
            switch mediaState {
            case "played": return L("Работает")
            case "failed": return L("Видео не загрузилось")
            case "stalled": return L("Видео остановилось")
            default:
                if pageOutcome == .short { return L("Неполный ответ сайта") }
                return mediaEvidence == nil ? L("Сайт доступен · видео не проверено") : L("Не удалось подтвердить воспроизведение")
            }
        }
        switch youtube {
        case .fail: return L("не открывается")
        case .checking: return L("проверяю…")
        default: return L("Нет данных")
        }
    }

    var serviceNotice: String? {
        if offline { return L("Нет подключения к сети") }
        if status.vpn { return L("VPN может влиять на результаты проверки") }
        if pageOutcome == .limited { return L("Слишком много запросов") }
        if youtube == .fail && discord == .fail { return L("Сервисы недоступны. Проверьте сеть и системный прокси.") }
        return nil
    }

    var videoContext: String {
        let strategy = Strategy(name: status.strategy)
        guard strategy.isWindows else { return "window=n/a" }
        return "strategy=\(status.strategy) · windowSetting=\(status.videoWindow)"
    }

    func inspectStall(decoding: Bool = false, empty: Bool = false) {
        guard !demo, Snapshot.folder == nil, !asleep, status.running, !status.vpn, Date().timeIntervalSince(lastStallProbe) >= 30 else { return }
        lastStallProbe = Date()
        let strategy = status.strategy
        let recent = lastStallProbe.timeIntervalSince(lastStrategyChange) < 30
        let revision = networkRevision
        let generation = videoGeneration
        Task {
            async let internet = Health.internetReady()
            async let video = Health.videoEndpoint()
            let (online, endpoint) = await (internet, video)
            guard revision == networkRevision, generation == videoGeneration, strategy == status.strategy, !asleep, status.running, !status.vpn else { return }
            let hint = StallHint.classify(online: online, endpoint: endpoint, decoding: decoding, empty: empty)
            let context = recent ? " · " + L("Стратегия менялась за последние 30 с") : ""
            PlaybackLog.write(hint.label + context + " · " + videoContext + " · Googlevideo 204 · \(endpoint) · Apple HTTP · \(online ? "OK" : "fail")")
        }
    }

    func markStall() {
        inspectStall()
        func ago(_ date: Date?) -> String {
            guard let date, date != .distantPast else { return "-" }
            return "\(max(0,Int(Date().timeIntervalSince(date))))s"
        }
        let strategy = Strategy(name: status.strategy)
        let label = strategy.isWindows || strategy.isAdaptive ? status.strategy : "local"
        let details = [
            "strategy=\(label)", "pack=\(status.pack)", "VPN=\(status.vpn)", "zapret=\(status.running)",
            "network=\(networkRevision)", "change=\(ago(networkChangedAt))", "sleep=\(ago(sleepAt))", "wake=\(ago(wakeAt))",
            "check=\(ago(lastHealth))", "windowSetting=\(status.videoWindow)", "monitor=\(playbackTest != nil)", "sample=\(mediaState)",
        ]
        addQuality(QualityPoint(event: .reported))
        PlaybackLog.write(L("Пользователь отметил зависание") + " · " + details.joined(separator: " · "))
    }
}
