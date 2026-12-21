import Foundation

extension AppModel {
    var probingPlayback: Bool { videoTask != nil && status.running && !status.vpn }

    func invalidatePlayback() {
        longProbe?.cancel()
        youtube = .unknown
        discord = .unknown
        voice = .unknown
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

    nonisolated static func playbackStatus(page: Health.State, media: String) -> Bool? {
        guard page.isOK else { return page == .fail ? false : nil }
        switch media {
        case "played": return true
        case "failed", "stalled": return false
        default: return nil
        }
    }

    var youtubeDisplay: Health.State {
        if videoTask != nil && !youtubeReady { return .checking }
        if offline { return .unknown }
        guard youtube.isOK else { return youtube }
        switch Self.playbackStatus(page: youtube, media: mediaState) {
        case true: return .ok(L("Работает"))
        case false: return .fail
        default: return .ok(L("Нет данных"))
        }
    }

    private func checkDiscord(voiceOnly: Bool, generation: Int) async {
        let value = voiceOnly ? await Health.voice() : await Health.discord()
        guard generation == videoGeneration, !Task.isCancelled else { return }
        if voiceOnly { voice = value } else { discord = value }
        updateWidget()
    }
    func checkHealth(force: Bool = false) async {
        guard statusConfirmed, !demo, Snapshot.folder == nil, !asleep, !offline, check?.finished != false, deep?.finished != false else { return }
        if let existing = videoTask { await existing.value; return }
        let eligible = status.running && !status.vpn && !offline && !status.strategy.isEmpty
        let age = Date().timeIntervalSince(lastHealth)
        let limited = pageOutcome == .limited && age < 60
        guard force || age > 30 || (eligible && mediaEvidence == nil) else { return }
        let generation = videoGeneration
        let name = status.strategy
        let task = Task {
            let wasDown = youtube == .fail || discord == .fail
            discord = .checking
            voice = .checking
            async let d: Void = checkDiscord(voiceOnly: false, generation: generation)
            async let v: Void = checkDiscord(voiceOnly: true, generation: generation)
            let (page, outcome, speed, latency) = limited ? (Health.State.unknown, PageOutcome.limited, nil, nil) : await Health.youtube()
            var evidence: Measurement?
            let monitoring = playbackTest != nil
            if generation == videoGeneration && !monitoring && page.isOK && eligible && !Task.isCancelled {
                var sample = await VideoProbe.sample()
                if sample == "unknown", !Task.isCancelled {
                    sample = await VideoProbe.sample()
                }
                let result = CheckResult(name: name, ok: sample == "played", kbps: 0, voice: false, media: sample, voiceTested: false, tlsTested: false)
                evidence = Measurement(result: result, excluded: "")
            }

            guard generation == videoGeneration, !Task.isCancelled else { return }
            // Commit the entire snapshot on the main actor, with no suspension between fields.
            youtubeReady = true
            if !monitoring { mediaEvidence = evidence }
            pageOutcome = outcome
            youtube = page
            if !limited { lastHealth = Date() }
            _ = await (d, v)
            guard generation == videoGeneration, !Task.isCancelled else { return }
            videoTask = nil
            updateWidget()
            if eligible && !limited {
                if page.isOK && discord.isOK { lastHealthyServices = Date() }
                if let speed, connectionTrend.record(speed) {
                    let note = L("Скорость загрузки страницы YouTube снижается")
                    record(note)
                    PlaybackLog.write(note)
                    addQuality(QualityPoint(event: .slowdown))
                }
                addQuality(
                    QualityPoint(
                        speed: speed, latency: latency, video: mediaState, site: page.isOK ? true : page == .fail ? false : nil, gateway: discord, voice: voice)
                )
            }
            if eligible && wasDown && youtube.isOK && discord.isOK {
                record(L("Соединение восстановлено")); Notifier.send("zapret", L("Соединение восстановлено"), category: "recovery")
            }
            if !wasDown && (youtube == .fail || discord == .fail) && status.running && !status.vpn {
                record(youtube == .fail ? L("Не загрузилась страница YouTube") : L("Discord не отвечает"))
            }
            updateWidget()
        }
        youtubeReady = false
        videoTask = task
        await task.value
    }

    func togglePlaybackTest() {
        if let test = playbackTest { test.cancel(); longProbe?.cancel(); return }
        guard !probingPlayback, check?.finished != false, deep?.finished != false else { return }
        playbackTest = Task {
            while !Task.isCancelled {
                guard statusConfirmed, status.running, !status.vpn, !asleep, !offline, check?.finished != false, deep?.finished != false else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                let generation = videoGeneration
                let name = status.strategy
                let probe = Task {
                    var decoding = false
                    var empty = false
                    return await VideoProbe.sample(
                        extended: true,
                        onMetrics: {
                            decoding = $0; empty = $1
                        },
                        onState: { [self] value in
                            guard generation == videoGeneration, !Task.isCancelled, status.running, !status.vpn, status.strategy == name else { return }
                            if value == "stalled" && mediaState != value {
                                addQuality(QualityPoint(event: .stall)); inspectStall(decoding: decoding, empty: empty)
                            }
                            if value == "failed" { inspectStall(decoding: decoding, empty: empty) }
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
