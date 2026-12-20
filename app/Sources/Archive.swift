import SwiftUI
import UniformTypeIdentifiers

struct PreferencesCopy: Codable {
    var format = 1
    var date = Date()
    let sites: String
    let exclusions: String
    let favorites: [String]
    let hotkey: Bool
    var portable: PortableSettings? = nil
    func writeLists(to a: URL, excluding b: URL, previous: PreferencesCopy) throws {
        try sites.write(to: a, atomically: true, encoding: .utf8)
        do { try exclusions.write(to: b, atomically: true, encoding: .utf8) } catch {
            try previous.sites.write(to: a, atomically: true, encoding: .utf8); throw error
        }
    }
    static func load(_ url: URL) throws -> Self {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        return try decode(input.read(upToCount: 4_194_305) ?? Data())
    }
    static func decode(_ data: Data) throws -> PreferencesCopy {
        guard data.count <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
        let copy = try JSONDecoder().decode(Self.self, from: data)
        guard ((copy.format == 1 && copy.portable == nil) || (copy.format == 2 && copy.portable?.valid == true)), copy.favorites.count <= 1000,
            copy.favorites.allSatisfy({ !$0.isEmpty && $0.count <= 512 && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
            [copy.sites, copy.exclusions].allSatisfy({ text in
                !text.utf8.contains(0)
                    && text.split(whereSeparator: \.isNewline).allSatisfy { line in
                        let d = line.trimmingCharacters(in: .whitespaces)
                        return d.isEmpty || d.hasPrefix("#")
                            || (d.count <= 254 && d.contains(".") && d.allSatisfy { $0.isLetter || $0.isNumber || ".-_".contains($0) })
                    }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        return copy
    }
}

extension AppModel {
    static let archiveFolder = URL.applicationSupportDirectory.appending(path: "zapret-macos/backups", directoryHint: .isDirectory)
    static func copies() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: archiveFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("preferences-") && $0.pathExtension == "json" }.sorted {
            $0.lastPathComponent > $1.lastPathComponent
        }
    }
    func snapshotPreferences() throws -> PreferencesCopy {
        guard let a = listURL(false), let b = listURL(true), !demo else { throw CocoaError(.fileNoSuchFile) }
        let copy = PreferencesCopy(
            format: 2,
            sites: try String(contentsOf: a, encoding: .utf8), exclusions: try String(contentsOf: b, encoding: .utf8), favorites: favoriteOrder,
            hotkey: HotKey.enabled, portable: PortableSettings(status: status, dns: dns, custom: custom, login: loginItem))
        let data = try JSONEncoder().encode(copy)
        _ = try PreferencesCopy.decode(data)
        let fm = FileManager.default
        try fm.createDirectory(at: Self.archiveFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = Self.archiveFolder.appendingPathComponent("preferences-\(Int(copy.date.timeIntervalSince1970*1000))-\(UUID().uuidString).json")
        try data.write(to: url, options: .atomic)
        for old in Self.copies().dropFirst(30) { try? fm.removeItem(at: old) }
        return copy
    }
    func restorePreferences(_ copy: PreferencesCopy) throws {
        guard let a = listURL(false), let b = listURL(true) else { throw CocoaError(.fileNoSuchFile) }
        try finishInterruptedRestore()
        let previous = try snapshotPreferences()
        let pending = PendingRestore(before: previous, applied: copy, project: status.project)
        try JSONEncoder().encode(pending).write(to: Self.restoreMarker, options: .atomic)
        try copy.writeLists(to: a, excluding: b, previous: previous)
        favorites = Set(copy.favorites)
        saveFavoriteOrder(copy.favorites)
        HotKey.enabled = copy.hotkey
        try FileManager.default.removeItem(at: Self.restoreMarker)
        loadLists()
        listsChanged = true

    }
}

struct ArchiveControls: View {
    @Environment(AppModel.self) private var model
    @Binding var hotkey: Bool
    @State private var copies: [URL] = []
    @State private var pending: PreferencesCopy?
    @State private var errorText = ""
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Резервные копии", systemImage: "clock.arrow.circlepath").font(.headline)
                    Spacer()
                    Menu {
                        Button("Экспортировать…") { Task { await export() } }
                        Button("Импортировать…") { choose() }
                        Divider()
                        ForEach(copies, id: \.self) { url in
                            Button(dateLabel(url)) { read(url) }
                        }
                    } label: {
                        Label("Управлять", systemImage: "folder").font(.callout.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 7).background(.primary.opacity(0.08), in: Capsule())
                    }.plainMenu()
                        .disabled(model.busy || model.check?.finished == false || model.deep?.finished == false)
                }
                Text("Сохраните настройки, списки сайтов и свои стратегии в одном файле. На Mac остаются последние 30 копий.").font(.caption).foregroundStyle(
                    .secondary)
                if !errorText.isEmpty { Text(errorText).font(.caption).foregroundStyle(Theme.bad) }
            }
        }.onAppear { copies = AppModel.copies() }
            .confirmationDialog(
                "Заменить настройки и списки сайтов? Импорт может изменить DNS и работу служб.",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible
            ) {
                if let copy = pending {
                    Button("Восстановить") {
                        Task {
                            do {
                                try await model.importPreferences(copy)
                                hotkey = copy.hotkey
                                model.record(L("Настройки восстановлены"))
                                model.show(model.listsChanged ? L("Примените списки во вкладке сайтов") : L("Настройки восстановлены"))
                                copies = AppModel.copies()
                                errorText = ""
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                }
            }
    }
    private func dateLabel(_ url: URL) -> String {
        let ms = Double(url.deletingPathExtension().lastPathComponent.split(separator: "-").dropFirst().first ?? "0") ?? 0
        return Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .standard)
    }
    private func read(_ url: URL) {
        do {
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 4_194_304 else { throw CocoaError(.fileReadTooLarge) }
            pending = try PreferencesCopy.load(url)
        } catch { errorText = error.localizedDescription }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { read(url) }
    }
    private func export() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "zapret.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard await model.refreshStatus() else { throw CocoaError(.fileReadUnknown) }
            await model.refreshCustom()
            await model.refreshDNS()
            let copy = try model.snapshotPreferences()
            guard copy.portable?.valid == true else { throw CocoaError(.fileWriteUnknown) }
            try JSONEncoder().encode(copy).write(to: url, options: .atomic)
            copies = AppModel.copies()
            errorText = ""
        } catch { errorText = error.localizedDescription }
    }
}

/// Only undo writes still matching the interrupted restore. Never overwrite a later edit.
struct PendingRestore: Codable {
    let before: PreferencesCopy
    let applied: PreferencesCopy
    let project: String

    func undoLists(_ a: URL, _ b: URL) throws -> Bool {
        var conflict = false
        for (url, old, new) in [(a, before.sites, applied.sites), (b, before.exclusions, applied.exclusions)] {
            let current = try String(contentsOf: url, encoding: .utf8)
            if current == old { continue }
            guard current == new else { conflict = true; continue }
            try old.write(to: url, atomically: true, encoding: .utf8)
        }
        return !conflict
    }
}

extension AppModel {
    static var restoreMarker: URL { archiveFolder.appendingPathComponent("restore.pending") }

    func finishInterruptedRestore() throws {
        let marker = Self.restoreMarker
        guard FileManager.default.fileExists(atPath: marker.path) else { return }
        let change = try JSONDecoder().decode(PendingRestore.self, from: Data(contentsOf: marker))
        guard change.project == status.project, let a = listURL(false), let b = listURL(true) else { throw CocoaError(.fileReadUnknown) }
        _ = try PreferencesCopy.decode(JSONEncoder().encode(change.before))
        let clean = try change.undoLists(a, b)
        if favorites == Set(change.applied.favorites) { favorites = Set(change.before.favorites) }
        if HotKey.enabled == change.applied.hotkey { HotKey.enabled = change.before.hotkey }
        loadLists()
        listsChanged = true
        try FileManager.default.removeItem(at: marker)
        if !clean {
            throw NSError(domain: "zapret.restore", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Списки изменены вручную. Проверьте раздел «Сайты».")])
        }
    }
}
