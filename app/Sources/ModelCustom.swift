import Foundation

/// One of the user's own strategies (custom): a name and one line of the engine's options
struct CustomStrategy: Codable, Identifiable, Equatable {
    let name: String
    let options: String
    var id: String { name }
}

/// The user's own strategies: the script checks every option and takes a dry run of the engine before
/// it saves one, so a strategy that is here runs
extension AppModel {
    func refreshCustom() async {
        guard !demo else { return }
        let r = await Shell.run(["custom", "list", "--json"])
        custom = (try? JSONDecoder().decode([CustomStrategy].self, from: Data(r.out.utf8))) ?? []
    }

    /// nil on success, otherwise what the script said
    @discardableResult
    func addCustom(name: String, options: String) async -> String? {
        await runCustom(["custom", "add", name, options], success: L("Своя стратегия добавлена"))
    }

    @discardableResult
    func removeCustom(_ name: String) async -> String? {
        await runCustom(["custom", "remove", name], success: L("Своя стратегия убрана"))
    }

    /// a file, a link to one or a Windows .bat: the script translates and checks it
    @discardableResult
    func importCustom(_ source: String) async -> String? {
        await runCustom(["custom", "import", source], success: L("Стратегии импортированы"))
    }

    /// validation only: the engine takes the options, nothing is saved
    @discardableResult
    func checkCustom(_ options: String) async -> String? {
        await runCustom(["custom", "check", options], success: L("Движок принимает стратегию"))
    }

    /// the last report of a search: the script keeps it for the user and an issue
    func loadCheckReport() async {
        let r = await Shell.run(["check", "--report"])
        let text = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        checkReport = text.isEmpty ? (r.err.trimmingCharacters(in: .whitespacesAndNewlines)) : text
    }

    private func runCustom(_ args: [String], success: String) async -> String? {
        guard !busy else { return L("Не получилось") }
        lastAction = Date()
        busy = true
        defer { busy = false }
        var r = await Shell.run(args, root: true)
        if r.needsPassword {
            r = await Shell.admin(Shell.script, args)
        }
        await refreshStatus()
        await refreshStrategies()
        await refreshCustom()
        if r.ok {
            show(success)
            return nil
        }
        let lines = (r.out + "\n" + r.err).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last { !$0.isEmpty } ?? L("Не получилось")
    }
}
