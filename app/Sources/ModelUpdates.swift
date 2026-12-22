import AppKit
import Foundation

/// Updates: the latest release, installing it and going back, What's New, the integrity check, repair after a macOS update
extension AppModel {
    private var canCheckAutomatically: Bool {
        guard !Task.isCancelled, !demo, Snapshot.folder == nil, !offline, !asleep, !busy,
            !checkingUpdates, check?.finished != false, deep?.finished != false,
            NSApp.isActive, let window = NSApp.mainWindow
        else { return false }
        return window.isVisible && !window.isMiniaturized && window.isKeyWindow
    }

    /// The menu extra and launch at login must never initiate an update.
    func checkWhileOpen() async {
        guard canCheckAutomatically, Date() >= nextVersionCheck else { return }
        guard await refreshStatus() else { return }
        guard canCheckAutomatically, !status.version.isEmpty else { return }
        nextVersionCheck = Date().addingTimeInterval(900)
        if pendingAtLaunch && status.autoupdate {
            pendingAtLaunch = false
            let result = await updateRun(["update", "--apply"], automatic: true)
            if result.ok { await refreshStatus(); return }
            guard canCheckAutomatically else { return }
        }
        _ = await Shell.run(["pack", "foreground"], root: true)
        guard canCheckAutomatically else { return }
        nextVersionCheck = Date().addingTimeInterval(21600)
        guard status.autoupdate else { return }
        guard await fetchRemoteVersion(automatic: true) else {
            nextVersionCheck = Task.isCancelled ? .distantPast : Date().addingTimeInterval(900)
            return
        }
        guard canCheckAutomatically, status.autoupdate else { return }
        guard !versionsDiffer, updateAvailable, let version = remoteVersion else { return }
        let marker = "/opt/zapret-macos/pending-release/version"
        if (try? String(contentsOfFile: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) == version { return }
        let result = await Shell.run(["update", "--stage", version], root: true)
        if !result.ok { nextVersionCheck = Date().addingTimeInterval(3600) }

    }

    /// the latest release: …/releases/latest redirects to …/releases/tag/vX.Y.Z. only released
    /// versions are offered, not every change on GitHub
    @discardableResult
    private func fetchRemoteVersion(automatic: Bool = false) async -> Bool {
        // the screenshots show their own state, not GitHub's
        guard !demo else { return true }
        var v = await latestFromRedirect()
        // a provider or a proxy that rewrites the redirect: the same answer from the API
        if automatic && (!canCheckAutomatically || !status.autoupdate) { return false }
        if v == nil { v = await latestFromAPI() }
        if automatic && (!canCheckAutomatically || !status.autoupdate) { return false }
        guard let v else { return false }
        // the demo may have begun while GitHub answered
        guard !demo else { return true }
        remoteVersion = v
        return true
    }

    private func latestFromRedirect() async -> String? {
        let url = URL(string: "https://github.com/slow-ball/zapret-macos/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
            let tag = response.url?.lastPathComponent, tag.hasPrefix("v")
        else { return nil }
        let v = String(tag.dropFirst())
        return v.allSatisfy({ $0.isNumber || $0 == "." }) ? v : nil
    }

    /// api.github.com/repos/…/releases/latest: tag_name, the same "vX.Y.Z"
    private func latestFromAPI() async -> String? {
        struct Release: Decodable { let tag_name: String }
        guard let url = URL(string: "https://api.github.com/repos/slow-ball/zapret-macos/releases/latest") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let tag = (try? JSONDecoder().decode(Release.self, from: data))?.tag_name, tag.hasPrefix("v")
        else { return nil }
        let v = String(tag.dropFirst())
        return v.allSatisfy({ $0.isNumber || $0 == "." }) ? v : nil
    }

    /// the button: asks GitHub right now and says what it found
    func checkForUpdates() async {
        checkingUpdates = true
        let ok = await fetchRemoteVersion()
        checkingUpdates = false
        if !ok {
            show(L("GitHub не ответил — попробовать позже"))
        } else if updateAvailable, let v = remoteVersion {
            show(L("Доступна версия \(v)"))
        } else {
            show(L("Установлена последняя версия"))
        }
    }

    /// after an update: the changes of the new version, once. Not on the first launch
    func showWhatsNewOnce() {
        let seen = UserDefaults.standard.string(forKey: "seenVersion")
        guard !versionsDiffer, !status.version.isEmpty, seen != status.version else { return }
        UserDefaults.standard.set(status.version, forKey: "seenVersion")
        if seen != nil { showWhatsNew() }
    }

    func showWhatsNew() {
        whatsNew = Changelog.section(for: status.version, project: status.project)
        if whatsNew == nil { show(L("Список изменений не найден")) }
    }

    /// a macOS update may reset the sudoers rule, the services and the firewall rules: on the first
    /// launch on a new build of the system zapret checks and puts them back
    func repairAfterSystemUpdate() async {
        let build = ProcessInfo.processInfo.operatingSystemVersionString
        let seen = UserDefaults.standard.string(forKey: "osBuild")
        guard installed else { return }
        guard let seen else {
            UserDefaults.standard.set(build, forKey: "osBuild")
            return
        }
        guard seen != build else { return }
        var r = await Shell.run(["repair", "--json"], root: true)
        if r.needsPassword, !status.project.isEmpty {
            r = await Shell.admin(status.project + "/src/zapret.sh", ["repair", "--json"])
        }
        struct Repair: Decodable { let fixed: [String] }
        guard r.ok, let fixed = (try? JSONDecoder().decode(Repair.self, from: Data(r.out.utf8)))?.fixed else { return }
        UserDefaults.standard.set(build, forKey: "osBuild")
        if !fixed.isEmpty {
            let list = fixed.joined(separator: ", ")
            Notifier.send(L("macOS обновилась"), L("zapret всё проверил и восстановил: \(list)."))
        }
        await refreshStatus()
    }
    /// updates run without a password: the script installs only signed releases. a missing sudo rule falls
    /// back to the password dialog
    private func updateRun(_ args: [String], automatic: Bool = false) async -> Shell.Output {
        guard !busy, check?.finished != false, deep?.finished != false else {
            return Shell.Output(status: 1, out: "", err: L("Не получилось обновить"))
        }
        lastAction = Date()
        busy = true
        defer { busy = false }
        do { _ = try snapshotPreferences() } catch {
            return Shell.Output(status: 1, out: "", err: L("Не удалось создать копию") + " · " + error.localizedDescription)
        }
        var r = await Shell.run(args, root: true)
        if !automatic, r.needsPassword, !status.project.isEmpty {
            r = await Shell.admin(status.project + "/src/zapret.sh", args)
        }
        record("update · exit=\(r.status) · app=\(appVersion) · service=\(status.version)")
        return r
    }

    func update() async {
        let r = await updateRun(["update"])
        let confirmed = await refreshStatus(afterCommand: true)
        if !confirmed {
            show(L("Не удалось проверить состояние zapret"))
        } else if versionsDiffer {
            show(L("Обновление не завершено. Открой zapret из «Программ» и повтори попытку."))
        } else {
            show(r.ok ? L("Обновлено") : r.timedOut ? r.err : L("Не получилось обновить"))
            if r.ok { showWhatsNewOnce() }
        }
        await refresh(includeStatus: false)
        await checkIntegrity()
    }

    func rollback() async {
        guard !status.previous.isEmpty else { return }
        let to = status.previous
        let r = await updateRun(["update", "--to", to])
        show(r.ok ? L("Возвращена версия \(to)") : L("Не получилось вернуть версию"))
        if r.ok { UserDefaults.standard.set(to, forKey: "seenVersion") }
        await refresh()
        await checkIntegrity()
    }
    /// the files of /opt/zapret-macos against the signed release of their version (Integrity)
    func checkIntegrity() async {
        guard installed, !demo else { return }
        integrity = .checking
        integrity = await Integrity.check()
        if case .changed(let v, _) = integrity, integrityNotified != v {
            integrityNotified = v
            Notifier.send(L("Файлы zapret изменены"), L("Они не совпадают с подписанным релизом \(v). Переустановить — в разделе «Проверка»."))
        }
    }

    /// the same signed version again: the files of the release come back
    func reinstall() async {
        let v = status.version
        let r = await updateRun(["update", "--to", v])
        show(r.ok ? L("Версия \(v) переустановлена") : L("Не получилось переустановить"))
        await refresh()
        await checkIntegrity()
    }
}
