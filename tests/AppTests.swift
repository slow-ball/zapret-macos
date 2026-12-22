// Tests of the app's logic: how it reads what the script prints and what it writes itself.
// No Xcode: built together with the app's sources, which then have no main of their own.
//   xcrun swiftc -parse-as-library -D TESTING app/Sources/*.swift tests/AppTests.swift -o /tmp/apptests && /tmp/apptests

import Foundation
import SwiftUI

@main
struct AppTests {
    static var passed = 0
    static var failed = 0

    static func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what) \(detail())") }
    }

    static func eq<T: Equatable>(_ what: String, _ got: T, _ want: T) {
        check(what, got == want, "получено «\(got)», ожидалось «\(want)»")
    }

    @MainActor
    static func main() async {
        // Initialize AppKit on the main thread before constructing the SwiftUI model.
        _ = NSApplication.shared
        eq("виджет: страница без видео", AppModel.playbackStatus(page: .ok(nil), media: "unknown"), nil)
        eq("виджет: видео воспроизводится", AppModel.playbackStatus(page: .ok(nil), media: "played"), true)
        eq("виджет: остановка", AppModel.playbackStatus(page: .ok(nil), media: "stalled"), false)
        eq("виджет: нет страницы", AppModel.playbackStatus(page: .fail, media: "played"), false)
        eq("виджет: проверка не завершена", AppModel.playbackStatus(page: .checking, media: "played"), nil)
        let now = Date()
        eq("качество: сутки", QualityPoint.recent([QualityPoint(date: now.addingTimeInterval(-86400)), QualityPoint(date: now)], now: now).count, 1)
        eq("качество: нет данных", QualityPoint().failure, false)
        eq("качество: видео зависло", QualityPoint(video: "stalled").failure, true)
        let zero = "2026-12-18 01:00:31.943 Df playbackRate changed to 0.000000 for com.google.Chrome\n"
        let resume = "2026-12-18 01:00:40.943 Df playbackRate changed to 2.000000 for com.google.Chrome"
        eq("Chrome: возможный сбой", ChromePlayback.possibleStall(zero + resume)?.duration, 9)
        eq("Chrome: пауза", ChromePlayback.possibleStall(zero + "com.google.Chrome setting playback state to Paused\n" + resume), nil)
        eq("Chrome: короткий перерыв", ChromePlayback.possibleStall(zero + resume.replacingOccurrences(of: "40.943", with: "32.943")), nil)
        let a = Measurement(result: CheckResult(name: "test", ok: true, kbps: 700, voice: true), excluded: "")
        let b = Measurement(result: CheckResult(name: "test", ok: false, kbps: 0, voice: false), excluded: "")
        var older = a
        older.date = Date().addingTimeInterval(-604801)
        let week = WeeklyResult.summarize([a, b, older])
        eq("статистика: неделя", week.first?.runs, 2)
        eq("статистика: сбои", week.first?.percent, 50)
        eq("статистика: скорость", week.first?.speed, 700)
        var tracker = PlaybackTracker()
        eq("плеер: ожидание запуска", tracker.update(position: 0, elapsed: 6, playing: true), nil)
        eq("плеер: запуск", tracker.update(position: 1, elapsed: 7, playing: true), nil)
        eq("плеер: короткая пауза", tracker.update(position: 1, elapsed: 9, playing: true), nil)
        check("плеер: зависание", tracker.update(position: 1, elapsed: 10, playing: true) != nil)
        eq("плеер: одно событие", tracker.update(position: 1, elapsed: 11, playing: true), nil)
        check("плеер: восстановление", tracker.update(position: 2, elapsed: 12, playing: true) != nil)
        eq("плеер: пауза вручную", tracker.update(position: 2, elapsed: 18, playing: false), nil)
        eq("плеер: число остановок", tracker.stalls, 1)
        check("плеер: пауза до таймаута", !tracker.needsRestart(at: 41))
        check("плеер: кадр не менялся 30 секунд", tracker.needsRestart(at: 42))
        _ = tracker.update(position: 0, elapsed: 43, playing: true)
        _ = tracker.update(position: 0.5, elapsed: 44, playing: true)
        check("плеер: новая шкала времени", !tracker.needsRestart(at: 73))
        check("плеер: нет первого кадра", PlaybackTracker().needsRestart(at: 30))
        await reliability()
        await commandChecks()
        backupChecks()
        status()
        strategies()
        events()
        urls()
        diagnostics()
        checks()
        changelog()
        report()
        print("app: \(passed) прошло, \(failed) не прошло")
        exit(failed == 0 ? 0 : 1)
    }

    @MainActor
    static func commandChecks() async {
        func run(_ script: String, timeout: TimeInterval = 2) async -> Shell.Output {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            return await Shell.execute(process, timeout: timeout)
        }

        let child = await run("sleep 4 & echo done")
        check("потомок не задерживает завершение", child.ok && child.out == "done\n")
        let large = await run("head -c 262144 /dev/zero >&2; head -c 262144 /dev/zero")
        check("оба потока больше буфера", large.ok && large.out.utf8.count == 262144 && large.err.utf8.count == 262144)
        eq("stop timeout", Shell.commandTimeout("stop"), 30)
        eq("start timeout", Shell.commandTimeout("start"), 65)
        check("update timeout", Shell.commandTimeout("update").isFinite)
        check("fallback timeout", Shell.commandTimeout(nil).isFinite)
        let stalled = await run("exec sleep 10", timeout: 0.15)
        check("зависшая команда", stalled.timedOut && !stalled.ok)
        let next = await run("echo retry; echo error >&2; exit 7")
        check("следующая команда после таймаута", next.status == 7 && next.out == "retry\n" && next.err == "error\n")
    }

    @MainActor
    static func reliability() async {
        let ok = "HTTP 204 · 45 ms"
        check("both failed", StallHint.classify(online: false, endpoint: "timeout") == .network)
        check("video path", StallHint.classify(online: true, endpoint: "DNS") == .videoPath)
        check("no false attribution", StallHint.classify(online: false, endpoint: ok) == .unclear)
        check("empty buffer", StallHint.classify(online: true, endpoint: ok, empty: true) == .emptyBuffer)
        check("decode", StallHint.classify(online: true, endpoint: ok, decoding: true) == .decoding)
        check("search by two terms", SettingsPage.matches("CHROME паузы", "Отмечать паузы в Chrome"))
        check("search by alias", SettingsPage.matches("хром", "Паузы в Chrome"))
        check("search excludes unrelated", !SettingsPage.matches("DNS", "Сеть VPN"))
        eq("strip paths", SiteProbe.domain("https://Example.org/path?q=foo"), "example.org")
        eq("ignore credentials", SiteProbe.domain("https://login@example.org/"), nil)
        eq("invalid host", SiteProbe.domain("--output"), nil)
        for (code, response, stage) in [
            (6, "000 0 0 0", 0), (7, "000 0.1 0 0", 1), (60, "000 0.1 0.2 0", 2), (28, "000 0.1 0.2 0.3", 3), (0, "403 1 2 3", 3), (0, "200 1 2 3", 4),
            (0, "301 1 2 3", 4),
        ] {
            eq("HTTPS stage", SiteProbe.classify("example.org", Shell.Output(status: Int32(code), out: response, err: "")).completed, stage)
        }
        let model = AppModel(background: false)
        model.demo = true
        model.status.telegramRunning = true
        model.telegramClientRunning = false
        eq("Telegram закрыт — открыть", model.shouldOpenTelegram, true)
        model.telegramClientRunning = true
        eq("Telegram без подключения — настроить", model.shouldOpenTelegram, false)
        model.status.telegramConnected = true
        eq("Telegram подключён — не добавлять", model.shouldOpenTelegram, true)
        model.status.telegramRunning = false
        model.status.telegramConnected = false
        model.strategies = (1...4).map { Strategy(name: "nfqws general (ALT\($0))") }
        model.favorites = Set(model.strategies.map(\.name))
        eq("Меню: все избранные", model.favoriteStrategies.count, 4)
        let first = model.strategies[0].name
        let last = model.strategies[3].name
        model.saveFavoriteOrder(model.strategies.map(\.name))
        check("drag favorite", model.moveFavorite(last, to: first))
        eq("favorite order", model.favoriteStrategies.first?.name, last)
        check("unknown favorite", !model.moveFavorite("unknown", to: first))
        check("menu search", model.strategies[0].matches(" general   alt1 "))
        model.strategies = []

        model.status.running = true
        model.status.strategy = "fixture"
        let export = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        do {
            defer { try? FileManager.default.removeItem(at: export) }
            try await model.writeQuality(to: export)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            unzip.arguments = ["-p", export.path]
            let data = await Shell.execute(unzip, timeout: 5)
            eq("ZIP: параметры", data.ok && data.out.contains("autofix"), true)
            eq("ZIP: без личных данных", data.out.contains("fixture") || data.out.contains("/Users/") || data.out.contains("https://"), false)
        } catch { eq("ZIP: создание", false, true) }
        model.youtube = .ok(nil)
        eq("429 не означает отказ сети", PageOutcome.classify(429, bytes: 0), .limited)
        eq("короткий HTML неоднозначен", PageOutcome.classify(200, bytes: 100), .short)
        eq("интервалы восстановления", AppModel.retryDelays.reduce(0, +), 49)
        for (sample, expected) in [("failed", L("Видео не загрузилось")), ("stalled", L("Видео остановилось")), ("played", L("Работает"))] {
            model.mediaEvidence = Measurement(result: CheckResult(name: "fixture", ok: true, kbps: 0, voice: false, media: sample), excluded: "")
            eq("плеер \(sample)", model.playbackText, expected)
            let report = model.reportSnapshot()
            check("отчёт согласован с плеером", report.contains(expected) && !report.contains("fixture"))
            eq("виджет согласован с плеером", model.youtubeDisplay.isOK, sample == "played")
        }
        let rev = model.networkRevision
        model.networkChanged()
        eq("смена маршрута", model.networkRevision, rev + 1)
        check("устаревшее видео сброшено", model.mediaEvidence == nil)
        eq("ручная стратегия сохранена", model.status.strategy, "fixture")
        let safe = AppModel.scrub("https://example.com/a?token=abcdef\n/Users/Alice/file\nsecret=private")
        check("приватность", !["example.com", "Alice", "abcdef", "private"].contains(where: safe.contains))
        let strategy = Strategy(name: "fixture")
        // Use the same AppKit bitmap capture as Snapshot. ImageRenderer can require Metal
        // when its lazy CGImage is read back on a virtual Intel Mac.
        func bitmap<V: View>(_ view: V) -> CGImage? {
            let host = NSHostingView(rootView: view)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep.cgImage
        }
        func image(_ star: Bool, _ speed: Bool) -> CGImage? {
            let view = StrategyTools(strategy: strategy, star: star, speed: speed).environment(model).padding(4).background(Color.white)
            return bitmap(view)
        }
        guard let base = image(false, false), let star = image(true, false), let speed = image(false, true) else { check("рендер кнопок", false); return }
        func half(_ image: CGImage, _ right: Bool) -> Data {
            let w = image.width / 2, h = image.height
            var data = Data(count: w * h * 4)
            data.withUnsafeMutableBytes { raw in
                let ctx = CGContext(
                    data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.draw(image, in: CGRect(x: right ? -w : 0, y: 0, width: image.width, height: h))
            }
            return data
        }
        check("звезда подсвечивается отдельно", half(base, false) != half(star, false) && half(base, true) == half(star, true))
        check("замер подсвечивается отдельно", half(base, true) != half(speed, true) && half(base, false) == half(speed, false))
        for text in ["Сайт доступен · видео не проверено", "Website reachable · playback unconfirmed"] {
            func card(_ detail: String) -> CGImage? {
                bitmap(
                    ServiceCard(name: "YouTube", symbol: "play", tint: .red, state: .ok(nil), detail: detail)
                        .environment(model).frame(width: 165).fixedSize(horizontal: false, vertical: true)
                )
            }
            check("узкая карточка переносит текст \(text)", (card(text)?.height ?? 0) > (card("OK")?.height ?? 0))
        }
        check("пустое избранное", model.favoriteStrategies.isEmpty)
    }

    static func backupChecks() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let a = root.appendingPathComponent("a")
            let b = root.appendingPathComponent("b")
            var trend = ConnectionTrend()
            let drops = [1000, 1000, 1000, 800, 600, 400].enumerated().map { trend.record($0.element, at: Date(timeIntervalSince1970: Double($0.offset * 60))) }
            check("speed trend", drops == [false, false, false, false, false, true])
            var buffer = BufferTrend()
            check("buffer trend", (3...10).reversed().filter { buffer.record(Double($0), playing: true) } == [3])
            var source = Status()
            source.game = "off"
            source.scope = "all"
            let settings = PortableSettings(status: source, dns: "", custom: [], login: false)
            let settingsData = try JSONEncoder().encode(settings)
            let readback = try JSONDecoder().decode(PortableSettings.self, from: settingsData)
            check("portable settings", readback.valid && readback.changes(from: source).isEmpty)
            check("unknown DNS", !PortableSettings(status: source, dns: "unknown-provider", custom: [], login: false).valid)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            for name in ["project", "backups", "menubar", "keep", "com.zapret-macos.app/release"] {
                try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            try FileManager.default.createSymbolicLink(
                at: folder.appendingPathComponent("YouTube.log"), withDestinationURL: folder.appendingPathComponent("keep"))
            let plan = AppModel.uninstallItems(support: folder, caches: folder, project: folder.appendingPathComponent("project").path)
            eq("uninstall owned files", plan.map(\.lastPathComponent).sorted(), ["backups", "menubar", "project", "release"])
            check(
                "uninstall external project",
                !AppModel.uninstallItems(support: folder, caches: folder, project: "/external").contains { $0.lastPathComponent == "project" })
            for file in plan { try FileManager.default.removeItem(at: file) }
            check("uninstall keeps unrelated data", FileManager.default.fileExists(atPath: folder.appendingPathComponent("keep").path))
            let previous = PreferencesCopy(sites: "a.example", exclusions: "b.example", favorites: [], hotkey: false)
            var copy = PreferencesCopy(sites: "# test\nc.example\n", exclusions: "d.example", favorites: ["demo"], hotkey: true)
            let data = try JSONEncoder().encode(copy)
            let read = try PreferencesCopy.decode(data)
            eq("копия: избранное", read.favorites, ["demo"])
            try read.writeLists(to: a, excluding: b, previous: previous)
            eq("копия: список", try String(contentsOf: a, encoding: .utf8), copy.sites)
            eq("копия: исключения", try String(contentsOf: b, encoding: .utf8), copy.exclusions)
            do { try read.writeLists(to: a, excluding: root, previous: previous); check("ошибка записи", false) } catch {
                eq("копия: откат", try String(contentsOf: a, encoding: .utf8), previous.sites)
            }
            let pending = PendingRestore(before: previous, applied: copy, project: "test")
            try read.writeLists(to: a, excluding: b, previous: previous)
            try "edited".write(to: b, atomically: true, encoding: .utf8)
            check("копия: обнаружен конфликт", try !pending.undoLists(a, b))
            eq("копия: возвращена своя запись", try String(contentsOf: a, encoding: .utf8), previous.sites)
            eq("копия: ручная правка осталась", try String(contentsOf: b, encoding: .utf8), "edited")
            copy.format = 99
            check("неподдерживаемая версия", (try? PreferencesCopy.decode(JSONEncoder().encode(copy))) == nil)
            copy = PreferencesCopy(sites: "bad/path", exclusions: "", favorites: [], hotkey: true)
            check("проверка домена", (try? PreferencesCopy.decode(JSONEncoder().encode(copy))) == nil)
            let measurement = Measurement(
                result: CheckResult(name: "test", ok: false, kbps: 0, voice: false, pass: "2/4", media: "stalled"), excluded: "discord.com")
            let saved = try JSONDecoder().decode(Measurement.self, from: JSONEncoder().encode(measurement))
            eq("история: медиа", saved.result.media, "stalled")
            eq("история: пропуски", saved.excluded, "discord.com")
        } catch { check("копии", false, String(describing: error)) }
    }

    // status --json of the script
    static func status() {
        let full =
            #"{"version":"1.1.0","previous":"1.0.0","installed":true,"running":true,"strategy":"nfqws general (ALT13)","engine":"nfqws","scope":"smart","game":"off","telegram":true,"telegramRunning":false,"telegramLink":"tg://x","flowsealTelegram":false,"autostart":true,"autofix":false,"autoupdate":true,"vpn":true,"vpnKeep":true,"ipv6":true,"found":3,"sites":1,"project":"/p"}"#
        let s = try? JSONDecoder().decode(Status.self, from: Data(full.utf8))
        eq("статус: версия", s?.version, "1.1.0")
        eq("статус: предыдущая", s?.previous, "1.0.0")
        eq("статус: режим", s?.scope, "smart")
        eq("статус: найдено", s?.found, 3)
        eq("статус: VPN не уступает", s?.vpnKeep, true)
        // the root copy of the script may be older than the app: missing keys keep their defaults
        let old = try? JSONDecoder().decode(Status.self, from: Data(#"{"version":"2.2.1","running":true}"#.utf8))
        eq("старый скрипт: версия", old?.version, "2.2.1")
        eq("старый скрипт: предыдущей нет", old?.previous, "")
        eq("старый скрипт: режим по умолчанию", old?.scope, "all")
        // one key of a wrong type doesn't throw the whole status away
        let odd = try? JSONDecoder().decode(Status.self, from: Data(#"{"version":"1.1.0","found":"много","running":true}"#.utf8))
        eq("кривой ключ: остальное на месте", odd?.running, true)
        eq("кривой ключ: свой по умолчанию", odd?.found, 0)
        eq("старый скрипт: Telegram не подключён", old?.telegramConnected, false)
        var telegram = Status()
        eq("прокси выключен", telegram.telegramState, .off)
        telegram.telegram = true
        eq("прокси остановлен", telegram.telegramState, .stopped)
        telegram.telegramRunning = true
        eq("прокси ждёт клиента", telegram.telegramState, .ready)
        telegram.telegramConnected = true
        eq("Telegram подключён", telegram.telegramState, .connected)
        telegram.telegramReachable = false
        eq("соединение с локальным прокси не означает доступность Telegram", telegram.telegramState, .unreachable)
        // the keys of the ladder in words
        eq("лестница: группа видео", LadderLive.title("sn-4g5e6nsz.googlevideo.com"), "Видео YouTube · sn-4g5e6nsz")
        eq("лестница: QUIC", LadderLive.title("quic:youtube.com"), "youtube.com · QUIC")
        eq("лестница: голос", LadderLive.title("voice"), "Голос Discord")
        eq("лестница: сайт", LadderLive.title("github.com"), "github.com")
        // found sites: why the engine took them, absent when it didn't say
        let found = try? JSONDecoder().decode(
            [FoundSite].self, from: Data(#"[{"site":"a.com","strategy":"","why":"rst"},{"site":"b.com","strategy":"x"}]"#.utf8))
        eq("найденный: причина", found?.first?.whyText, L("сброс соединения"))
        eq("найденный от старого скрипта: без причины", found?.last?.whyText, nil)
    }

    static func strategies() {
        let w = Strategy(name: "nfqws general (ALT13)")
        eq("Windows: название без префикса", w.title, "general (ALT13)")
        eq("Windows: вид", w.kind, "Windows")
        let m = Strategy(name: "macos (ALT5)")
        eq("своя: название как есть", m.title, "macos (ALT5)")
        eq("своя: вид", m.kind, "macOS")
        eq("найденная глубоким подбором — macOS", Strategy(name: "Глубокий подбор: example.com").kind, "macOS")
    }

    // check --json and deep --json
    static func events() {
        check("не событие: обычный текст", scriptEvent("  ✓ zapret запущен") == nil)
        check("не событие: JSON без event", scriptEvent(#"{"site":"x"}"#) == nil)
        var run = CheckRun()
        for line in [
            #"{"event":"start","total":"37"}"#, #"{"event":"base","pass":"1/4","voice":"0"}"#,
            #"{"event":"result","name":"nfqws general","ok":"1","pass":"4/4","kbps":"6950","voice":"1","tls12":"1"}"#,
            #"{"event":"result","name":"macos","ok":"0","pass":"0/4"}"#,
            #"{"event":"result","name":"macos (ALT2)","ok":"0","partial":"1","pass":"3/4","kbps":"120"}"#,
            #"{"event":"finish","best":"nfqws general","kbps":"6950","voice":"1","tls12":"1"}"#,
        ] {
            if let e = scriptEvent(line) { run.apply(e) }
        }
        eq("подбор: всего", run.total, 37)
        eq("подбор: без zapret", run.baseline, "1/4")
        eq("подбор: результатов", run.results.count, 3)
        eq("подбор: скорость", run.results.first?.kbps, 6950)
        eq("подбор: голос", run.results.first?.voice, true)
        eq("подбор: TLS 1.2", run.results.first?.tls12, true)
        eq("подбор: неудачная", run.results.last?.ok, false)
        eq("подбор: лучшая", run.best, "nfqws general")
        eq("подбор: без ошибки", run.error, nil)
        eq("подбор: частичная", run.results.last?.partial, true)
        var single = CheckRun(target: "test")
        single.apply(["event": "excluded", "hosts": "discord.com"])
        single.apply(["event": "result", "name": "test", "voice": "-", "pass": "2/3", "media": "played", "passed": "www.youtube.com i.ytimg.com "])
        eq("тест: без применения", single.best, nil)
        eq("тест: VPN", single.excluded, "discord.com")
        eq("тест: голос пропущен", single.results.first?.voiceTested, false)
        eq("тест: видео", single.results.first?.media, "played")
        eq("тест: неполный результат", single.results.first?.pass, "2/3")
        eq("тест: доступные адреса", single.results.first?.passed, Set(["www.youtube.com", "i.ytimg.com"]))
        eq("тест: старый формат без адресов", run.results.first?.passed, nil)
        var partly = CheckRun()
        partly.apply(["event": "finish", "best": "macos (ALT2)", "partial": "1"])
        check("подбор: лучшая открывает не всё", partly.best != nil && partly.partial)
        var none = CheckRun()
        none.apply(["event": "finish", "best": ""])
        check("подбор: ничего не нашлось — ошибка", none.best == nil && none.error != nil)

        var deep = DeepRun(site: "example.com")
        deep.apply(["event": "start", "site": "example.com", "total": "110"])
        deep.apply(["event": "progress", "tested": "7", "option": "--dpi-desync=fake"])
        eq("глубокий: всего", deep.total, 110)
        eq("глубокий: проверено", deep.tested, 7)
        deep.apply(["event": "progress", "tested": "", "option": "x"])
        eq("глубокий: пустое число не обнуляет", deep.tested, 7)
        deep.apply(["event": "finish", "strategy": "", "reason": "open"])
        check("глубокий: открывается и так", deep.finished && deep.strategy == nil && deep.reason == "open")
    }

    // diag --tags
    static func diagnostics() {
        for url in ["https://www.youtube.com/", "http://example.org/Case?ID=X"] {
            eq("Регистр ссылки в проверке", sentenceCapitalized(url), url)
        }
        eq("Регистр обычной проверки", sentenceCapitalized("работает"), "Работает")
        let out = """
            zapret-macos 1.1.0, macOS 26.1, arm64

            zapret
              ✓ установлен
              ✗ не запущен
                @fix start
              · автопочинка выключена

            Сеть
              ! включён VPN — пока он работает, zapret не участвует
            """
        let s = DiagSection.parse(out)
        eq("диагностика: разделов", s.count, 3)
        eq("диагностика: раздел", s[1].title, "zapret")
        eq("диагностика: пунктов", s[1].items.count, 3)
        check("диагностика: ✓ — норма", s[1].items[0].kind == .ok)
        check("диагностика: ✗ — плохо", s[1].items[1].kind == .bad)
        eq("диагностика: кнопка у пункта выше", s[1].items[1].fix, "start")
        eq("диагностика: без кнопки", s[1].items[0].fix, nil)
        check("диагностика: · — сведения", s[1].items[2].kind == .info)
        eq("диагностика: значок отрезан", s[1].items[2].text, "автопочинка выключена")
        check("диагностика: ! — предупреждение", s[2].items[0].kind == .warn)
        let orphan = DiagSection.parse("  ✓ без раздела")
        eq("пункт без раздела попадает в «zapret»", orphan.first?.title, "zapret")
        eq("@fix без пункта не ломает разбор", DiagSection.parse("zapret\n  @fix start").first?.items.count, 0)
    }

    // the checks start with a capital, the journal is read by days
    static func checks() {
        eq("проверка: строчная буква", sentenceCapitalized("проверка сети"), "Проверка сети")
        eq("проверка: уже с большой", sentenceCapitalized("DNS отвечает"), "DNS отвечает")
        eq("проверка: цифра в начале", sentenceCapitalized("1 правило файрвола"), "1 правило файрвола")
        eq("проверка: пустая строка", sentenceCapitalized(""), "")

        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: log) }
        do {
            let tail = "first\n" + String(repeating: "x", count: 262_138)
            try Data(("old\n" + tail).utf8).write(to: log)
            eq("журнал: строка на границе", JournalPage.tail(log.path).first, "first")
            try Data(("old" + tail).utf8).write(to: log)
            eq("журнал: пропуск неполной строки", JournalPage.tail(log.path).count, 1)
        } catch { check("журнал: тестовый файл", false, error.localizedDescription) }
        let line = JournalPage.split("2026-12-09 14:11:03 start nfqws general")
        eq("журнал: время строки", line.time, "14:11:03")
        eq("журнал: текст строки", line.text, "start nfqws general")
        let plain = JournalPage.split("просто строка")
        eq("журнал: строке без времени нечего показывать", plain.time, "")
        eq("журнал: строка без времени целиком", plain.text, "просто строка")

        var monitor = EngineMonitor()
        for i in 1...6 { monitor.sample(pid: 8, rss: i * 16000, ready: true) }
        check("sustained growth", monitor.warning != nil)
        monitor.sample(pid: 9, rss: 4200, ready: false)
        check("reset after restart", monitor.warning == nil)
        for _ in 1...2 { monitor.sample(pid: 9, rss: 4300, ready: false) }
        check("persistent problem", monitor.warning != nil)
        monitor.sample(pid: 9, rss: 4300, ready: true)
        check("ready again", monitor.warning == nil)
        let repeats = JournalPage.days(["2026-12-09 10:00:02 error", "2026-12-09 10:00:01 error", "2026-12-08 10:00:01 error"])
        eq("daily repeated messages", repeats.first?.lines.first?.count, 2)
        eq("new day", repeats.count, 2)
        let days = JournalPage.days([
            "2026-12-09 10:00:01 старт", "2026-12-09 09:00:01 смена стратегии", "2026-12-08 23:59:59 стоп", "без времени",
        ])
        eq("журнал: дней", days.count, 3)
        eq("журнал: порядок дней", days.map(\.date), ["2026-12-09", "2026-12-08", ""])
        eq("журнал: строк в первом дне", days.first?.lines.count, 2)
        eq("журнал: день без даты", JournalPage.dayTitle(""), L("Без даты"))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        eq("журнал: сегодня", JournalPage.dayTitle(formatter.string(from: Date())), L("Сегодня"))
        eq(
            "журнал: вчера",
            JournalPage.dayTitle(formatter.string(from: Calendar.current.date(byAdding: .day, value: -1, to: Date())!)), L("Вчера"))
    }

    // zapret:// actions: the host names the action, the query carries its arguments
    static func urls() {
        let c = URLCommand.parse(URL(string: "zapret://check")!)
        eq("ссылка: действие", c?.action ?? "", "check")
        check("ссылка: без аргументов", c?.query.isEmpty == true)
        let p = URLCommand.parse(URL(string: "zapret://page?page=diagnostics")!)
        eq("ссылка: страница", p?.query["page"] ?? "", "diagnostics")
        let s = URLCommand.parse(URL(string: "zapret://site?site=https://example.com/x")!)
        eq("ссылка: сайт", s?.query["site"] ?? "", "https://example.com/x")
        let v = URLCommand.parse(URL(string: "zapret://vpn?mode=keep")!)
        eq("ссылка: VPN", v?.query["mode"] ?? "", "keep")
        check("ссылка: чужая схема — не наша", URLCommand.parse(URL(string: "https://example.com")!) == nil)
        check("ссылка: без хоста — не наша", URLCommand.parse(URL(string: "zapret://")!) == nil)
    }

    // what's new
    static func changelog() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("zapret-changelog-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try? """
        # Изменения

        ## 1.1.0

        - Первое
          с переносом
        - Второе

        ## 1.0.0

        - Старое
        """.write(to: file, atomically: true, encoding: .utf8)
        let s = Changelog.section(for: "1.1.0", file: file.path)
        check("что нового: свой раздел", s?.contains("Первое") == true && s?.contains("Второе") == true)
        check("что нового: без чужого", s?.contains("Старое") == false)
        eq("что нового: нет раздела", Changelog.section(for: "9.9.9", file: file.path), nil)
        eq("что нового: нет файла", Changelog.section(for: "1.1.0", file: "/nonexistent"), nil)
    }

    // the problem report goes to a public issue: nothing personal
    static func report() {
        let s = AppModel.scrub("адрес 192.168.1.10, IPv6 2a00:1450:4010:c05::64, дом \(NSHomeDirectory())/zapret-macos")
        check("отчёт: IPv4 скрыт", !s.contains("192.168.1.10"), s)
        check("отчёт: IPv6 скрыт", !s.contains("2a00:1450"), s)
        check("отчёт: домашняя папка скрыта", !s.contains(NSHomeDirectory()) && s.contains("~/zapret-macos"), s)
        eq("отчёт: версии не трогаются", AppModel.scrub("zapret 1.1.0, macOS 26.1"), "zapret 1.1.0, macOS 26.1")
        eq("отчёт: время не трогается", AppModel.scrub("2026-10-28 12:34:56 start"), "2026-10-28 12:34:56 start")
        let log = [
            "2026-10-28 12:00:00 start nfqws general", "2026-10-28 12:00:05 site secret.example: reason=dpi works=1",
            "2026-10-28 12:00:06 learn: secret.example → macos", "2026-10-28 12:00:07 deep secret.example: --x",
            "2026-10-28 12:00:08 check: macos",
        ]
        let kept = AppModel.withoutSites(log)
        eq("журнал в отчёте: без проверенных сайтов", kept.count, 2)
        check("журнал в отчёте: остальное на месте", kept.first?.hasSuffix("start nfqws general") == true)
        check("отчёт: короткий IPv6 скрыт", !AppModel.scrub("шлюз fe80::1").contains("fe80::1"))
    }
}
