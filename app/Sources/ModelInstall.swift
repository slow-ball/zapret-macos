import AppKit
import Foundation
import ServiceManagement

/// Installing and removing zapret from the app
extension AppModel {
    /// back to how zapret starts out (zapret.sh reset): the user's lists and the switches stay
    func resetZapret() async {
        await privileged(["reset"], success: L("zapret сброшен"))
        check = nil
        deep = nil
        siteResult = nil
        await refresh()
    }

    /// installs without Terminal: the project from inside the app goes to ~/zapret-macos
    /// (unless it is there already), then its installer runs with the password dialog
    func installZapret() async {
        installing = true
        installError = nil
        defer { installing = false }
        let dest = NSHomeDirectory() + "/zapret-macos"
        let existing = (try? String(contentsOfFile: dest + "/src/VERSION", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bundled = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        if !FileManager.default.fileExists(atPath: dest + "/src/zapret.sh") || bundled.compare(existing, options: .numeric) == .orderedDescending {
            guard let payload = Bundle.main.resourcePath.map({ $0 + "/project" }),
                FileManager.default.fileExists(atPath: payload)
            else {
                installError = L("В приложении нет файлов проекта")
                return
            }
            do {
                try FileManager.default.createDirectory(atPath: dest, withIntermediateDirectories: true)
            } catch {
                installError = error.localizedDescription
                return
            }
            let copy = Process()
            copy.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
            copy.arguments = ["-a", "--exclude", "lists/list-user.txt", "--exclude", "lists/list-exclude-user.txt", payload + "/", dest + "/"]
            do { try copy.run() } catch {
                installError = error.localizedDescription
                return
            }
            copy.waitUntilExit()
            guard copy.terminationStatus == 0 else {
                installError = L("Не удалось скопировать файлы в \(dest)")
                return
            }
        }
        let r = await Shell.admin(dest + "/src/zapret.sh", ["install", "--no-app"])
        if r.ok {
            await refresh()
            show(L("zapret установлен"))
        } else if !r.err.contains("-128") && !r.err.localizedCaseInsensitiveContains("cancel") {
            installError = r.err.isEmpty ? L("Установка не удалась") : r.err
        }
    }

    /// removes zapret itself (with the password dialog: irreversible, so never passwordless);
    /// with everything, the app and the project folder go to the Trash too
    nonisolated static func uninstallItems(support: URL, caches: URL, project: String) -> [URL] {
        let fm = FileManager.default
        var items = [URL]()
        let cache = caches.appendingPathComponent("com.zapret-macos.app")
        if (try? cache.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false { items.append(cache.appendingPathComponent("release")) }
        if (try? support.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false {
            let bundled = support.appendingPathComponent("project")
            if !project.isEmpty && URL(fileURLWithPath: project).standardizedFileURL.path == bundled.path { items.append(bundled) }
            for name in ["YouTube.log", "backups", "menubar"] { items.append(support.appendingPathComponent(name)) }
        }
        return items.filter { fm.fileExists(atPath: $0.path) && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false }
    }

    func uninstallZapret(everything: Bool) async {
        busy = true
        let r = await Shell.admin(Shell.script, ["uninstall", "--yes"])
        busy = false
        guard r.ok else {
            if !r.err.contains("-128") { show(r.err.isEmpty ? L("Не удалось удалить") : r.err) }
            return
        }
        try? await SMAppService.mainApp.unregister()
        if everything {
            var items = [Bundle.main.bundleURL]
            let fm = FileManager.default
            let support = URL.applicationSupportDirectory.appendingPathComponent("zapret-macos")
            items += Self.uninstallItems(support: support, caches: URL.cachesDirectory, project: status.project)
            do {
                _ = try await NSWorkspace.shared.recycle(items)
                if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
                let widget = fm.homeDirectoryForCurrentUser.appendingPathComponent(
                    "Library/Containers/com.zapret-macos.app.widget/Data/Library/Application Support/status.json")
                if fm.fileExists(atPath: widget.path) { try fm.removeItem(at: widget) }
                if (try? fm.contentsOfDirectory(atPath: support.path))?.isEmpty == true {
                    try? fm.removeItem(at: support)
                }
                NSApp.terminate(nil)
            } catch { show(error.localizedDescription) }
        } else {
            status = Status()
            show(L("zapret удалён"))
        }
    }

    func installInTerminal() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Terminal", NSHomeDirectory() + "/zapret-macos/zapret.command"]
        try? p.run()
    }
}
