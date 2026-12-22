import Foundation

extension AppModel {
    var localMenuStrategies: [Strategy] {
        var seen = Set<String>()
        return (strategies + custom.map { Strategy(name: $0.name) }).filter { !$0.isWindows && !$0.isAdaptive && seen.insert($0.name).inserted }
    }
    var favoriteStrategies: [Strategy] {
        guard !favorites.isEmpty else { return [] }
        var pending = favorites
        let entries = ([Strategy.adaptive] + strategies + custom.map { Strategy(name: $0.name) }).filter { pending.remove($0.name) != nil }
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
        return favoriteOrder.compactMap { byName[$0] }
    }

    func saveFavoriteOrder(_ names: [String]) {
        var rest = favorites
        favoriteOrder = names.filter { rest.remove($0) != nil } + rest.sorted()
        if !demo { UserDefaults.standard.set(favoriteOrder, forKey: "favoriteStrategies") }
    }

    func moveFavorite(_ source: String, to target: String) -> Bool {
        guard source != target, let index = favoriteOrder.firstIndex(of: target), let old = favoriteOrder.firstIndex(of: source) else { return false }
        var names = favoriteOrder
        names.insert(names.remove(at: old), at: index)
        saveFavoriteOrder(names)
        return true
    }

    func refreshStrategies() async {
        guard installed, !demo else { return }
        let list = await Shell.run(["list"])
        guard list.ok, !Task.isCancelled else { return }
        strategies = list.out.split(separator: "\n").map { Strategy(name: String($0)) }
    }

    /// the page of the adaptive strategy: what the engine measured and did (nothing from a script without the ladder)
    func refreshLadderLive() async {
        guard !demo else { return }
        let r = await Shell.run(["ladder", "--live", "--json"])
        if let l = try? JSONDecoder().decode(LadderLive.self, from: Data(r.out.utf8)), l != ladderLive { ladderLive = l }
    }

    func refreshFound() async {
        guard !demo else { return }
        let r = await Shell.run(["found", "--json"])
        found = (try? JSONDecoder().decode([FoundSite].self, from: Data(r.out.utf8))) ?? []
    }

    func learn() async {
        guard !busy, check?.finished != false, deep?.finished != false else { return }
        learning = true
        // the other switches wait: learn swaps the engine's settings while it tests
        busy = true
        defer { busy = false }
        lastAction = Date()
        let job = Shell.Job()
        learnJob = job
        var r = await Shell.stream(["learn"], job: job) { _ in }
        if r.needsPassword {
            r = await Shell.admin(Shell.script, ["learn"])
        }
        learnJob = nil
        if job.cancelled {
            show(L("Подбор для сайтов отменён"))
        } else if r.ok {
            show(L("Стратегии для сайтов подобраны"))
        } else {
            show(r.err.split(separator: "\n").last.map(String.init) ?? L("Не получилось"))
        }
        await refreshStatus()
        await refreshFound()
        learning = false
    }

    func clearFound() async {
        await privileged(["found", "clear"], success: L("Найденные сайты очищены"))
        await refreshFound()
    }
}

extension AppModel {
    var previousPackAvailable: Bool {
        !status.pack.isEmpty
            && FileManager.default.fileExists(
                atPath: URL(fileURLWithPath: Shell.script).deletingLastPathComponent().appendingPathComponent("pack.previous/STAMP").path)
    }
    func rollbackPack() async {
        guard !busy, check?.finished != false, deep?.finished != false else { return }
        if await privileged(["pack", "rollback"], success: L("Пакет восстановлен")) {
            invalidatePlayback()
            await refreshStrategies()
            await checkHealth(force: true)
        }
    }
}
