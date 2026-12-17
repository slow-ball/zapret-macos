import Foundation

extension AppModel {
    var probingPlayback: Bool { videoTask != nil && status.running && !status.vpn }

    func invalidatePlayback() {
        longProbe?.cancel()
        videoGeneration += 1
        videoTask?.cancel()
        videoTask = nil
        pageOutcome = nil
        mediaEvidence = nil
        lastHealth = .distantPast
    }

    func recheckServices() async {
        await checkHealth(force: true)
    }

    var mediaState: String {
        guard let evidence = mediaEvidence, evidence.result.name == status.strategy, status.running, !status.vpn else { return "unknown" }
        return evidence.result.media
    }

    static func playbackStatus(page: Health.State, media: String) -> Bool? {
        guard page.isOK else { return page == .fail ? false : nil }
        switch media {
        case "played": return true
        case "failed", "stalled": return false
        default: return nil
        }
    }

    var youtubeDisplay: Health.State {
        if videoTask != nil { return .checking }
        if offline { return .unknown }
        guard youtube.isOK else { return youtube }
        switch Self.playbackStatus(page: youtube, media: mediaState) {
        case true: return .ok(L("Работает"))
        case false: return .fail
        default: return .ok(L("Нет данных"))
        }
    }

    func checkHealth(force: Bool = false) async {
        guard !demo, Snapshot.folder == nil, !asleep, !offline, check?.finished != false, deep?.finished != false else { return }
        if let existing = videoTask { await existing.value; return }
        let eligible = status.running && !status.vpn && !offline && !status.strategy.isEmpty
        let age = Date().timeIntervalSince(lastHealth)
        if pageOutcome == .limited && age < 60 { return }
        guard force || age > 30 || (eligible && mediaEvidence == nil) else { return }
        let generation = videoGeneration
        let name = status.strategy
        let task = Task {
            let wasDown = youtube == .fail || discord == .fail
            async let y = Health.youtube()
            async let d = Health.discord()
            async let v = Health.voice()
            let (page, outcome) = await y
            var evidence: Measurement?
            let monitoring = playbackTest != nil
            if !monitoring && page.isOK && eligible && !Task.isCancelled {
                var sample = await VideoProbe.sample()
                if sample == "unknown", !Task.isCancelled {
                    sample = await VideoProbe.sample()
                }
                let result = CheckResult(name: name, ok: sample == "played", kbps: 0, voice: false, media: sample, voiceTested: false, tlsTested: false)
                evidence = Measurement(result: result, excluded: "")
            }
            let (gateway, udp) = await (d, v)
            guard generation == videoGeneration, !Task.isCancelled else { return }
            // Commit the entire snapshot on the main actor, with no suspension between fields.
            videoTask = nil
            if !monitoring { mediaEvidence = evidence }
            pageOutcome = outcome
            youtube = page
            discord = gateway
            voice = udp
            lastHealth = Date()
            if wasDown && youtube.isOK && discord.isOK { record(L("Соединение восстановлено")) }
            if !wasDown && (youtube == .fail || discord == .fail) && status.running && !status.vpn {
                record(youtube == .fail ? L("Не загрузилась страница YouTube") : L("Discord не отвечает"))
            }
            updateWidget()
        }
        videoTask = task
        await task.value
    }

    func togglePlaybackTest() {
        if let test = playbackTest { test.cancel(); longProbe?.cancel(); return }
        guard !probingPlayback, check?.finished != false, deep?.finished != false else { return }
        playbackTest = Task {
            while !Task.isCancelled {
                guard !asleep, !offline, check?.finished != false, deep?.finished != false else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                let generation = videoGeneration
                let name = status.strategy
                let probe = Task {
                    await VideoProbe.sample(
                        extended: true,
                        onState: { [self] value in
                            guard generation == videoGeneration, !Task.isCancelled, status.running, !status.vpn, status.strategy == name else { return }
                            let result = CheckResult(
                                name: name, ok: value == "played", kbps: 0, voice: false, media: value, voiceTested: false, tlsTested: false)
                            mediaEvidence = Measurement(result: result, excluded: "")
                            updateWidget()
                        })
                }
                longProbe = probe
                let result = await probe.value
                longProbe = nil
                if generation == videoGeneration && result != "played" { try? await Task.sleep(for: .seconds(10)) }
            }
            playbackTest = nil
        }
    }
}
