import AppKit
import Foundation

/// Strategy search: the check of all strategies and the deep search for one site
extension AppModel {
    /// the likely strategies first, up to a good one; all: every strategy, the fastest wins
    func runCheck(all: Bool = false, one: Strategy? = nil) async {
        guard !busy, deep?.finished != false, check?.finished != false else { return }
        // Older helpers ignore --one and would apply a different strategy.
        if one != nil {
            let path = URL(fileURLWithPath: Shell.script).deletingLastPathComponent().appendingPathComponent("VERSION")
            let version = (try? String(contentsOf: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard version.compare("1.0.6", options: .numeric) != .orderedAscending else {
                check = CheckRun(target: one?.name, finished: true, error: L("Для отдельной проверки обновите службу zapret до 1.0.6"))
                return
            }
        }
        if probingPlayback || playbackTest != nil { invalidatePlayback() }
        let revision = networkRevision
        check = CheckRun(target: one?.name)
        let job = Shell.Job()
        checkJob = job
        let mode = UserDefaults.standard.bool(forKey: "pairedChecks") ? ["--paired"] : []
        let r = await Shell.stream(["check", "--json", "--playback"] + mode + (all ? ["--all"] : []) + (one.map { ["--one", $0.name] } ?? []), job: job) {
            [weak self] line in
            self?.handle(line)
        }
        checkJob = nil
        if networkRevision != revision || r.status == 75 {
            check = CheckRun(target: one?.name, finished: true, error: L("Сеть изменилась. Повторите проверку."))
            await refreshStatus()
            await checkHealth(force: true)
            return
        }
        if job.cancelled {
            check?.cancelled = true
        } else if !r.ok, check?.error == nil, check?.best == nil {
            check?.error = r.needsPassword ? L("Нет прав: перезапустить стратегию") : L("Подбор прервался")
        }
        check?.finished = true
        lastAction = Date()
        await refreshStatus()
        if let run = check { capture(run) }
        await checkHealth(force: true)
        // started from a notification or the hot key: the result is news too
        if one == nil, !NSApp.isActive, !job.cancelled {
            if let best = check?.best {
                Notifier.send(L("Стратегия подобрана"), L("Включена «\(Strategy(name: best).title)»."))
            } else {
                Notifier.send(L("Подбор не помог"), check?.error ?? L("Ни одна стратегия не прошла проверки."))
            }
        }
    }

    /// the deep search for one site: hundreds of options, the first working one becomes the site's strategy
    func runDeep(_ site: String) async {
        guard check?.finished != false, deep?.finished != false else { return }
        if probingPlayback || playbackTest != nil { invalidatePlayback() }
        let revision = networkRevision
        deep = DeepRun(site: site)
        lastAction = Date()
        let job = Shell.Job()
        deepJob = job
        let r = await Shell.stream(["deep", site, "--json"], job: job) { [weak self] line in
            self?.handleDeep(line)
        }
        deepJob = nil
        if networkRevision != revision || r.status == 75 {
            deep = DeepRun(site: site)
            deep?.error = L("Сеть изменилась. Повторите проверку.")
        } else if job.cancelled {
            deep?.cancelled = true
        } else if !r.ok, deep?.error == nil, deep?.finished != true {
            deep?.error = r.needsPassword ? L("Нет прав: перезапустить стратегию") : L("Подбор прервался")
        }
        deep?.finished = true
        lastAction = Date()
        await refreshStrategies()
        await refreshStatus()
        await checkHealth(force: true)
    }

    /// the trap of the script needs a few seconds to put the strategy back: the card says so meanwhile
    func cancelDeep() {
        deepJob?.cancel()
        deep?.option = L("Отменяю, возвращаю прежнюю стратегию…")
    }

    private func handleDeep(_ line: String) {
        if deepJob?.cancelled == true { return }
        if let e = scriptEvent(line) { deep?.apply(e) }
    }

    private func handle(_ line: String) {
        if let e = scriptEvent(line) { check?.apply(e) }
    }
}
