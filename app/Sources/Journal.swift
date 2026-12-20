import SwiftUI

/// What zapret, its engine and the Telegram proxy wrote: the logs in /var/log, newest first, with search
struct JournalPage: View {
    enum Source: String, CaseIterable, Identifiable {
        case zapret, engine, telegram, youtube
        var id: String { rawValue }
        var title: String {
            switch self {
            case .zapret: "zapret"
            case .engine: L("Движок")
            case .telegram: "Telegram"
            case .youtube: "YouTube"
            }
        }
        var path: String {
            switch self {
            case .zapret: "/var/log/zapret-macos.log"
            case .engine: "/var/log/zapret-macos-nfqws.log"
            case .telegram: "/var/log/zapret-macos-telegram.log"
            case .youtube: PlaybackLog.url.path
            }
        }
        var subtitle: String {
            switch self {
            case .zapret: L("Запуски, смена стратегий, подбор, обновления")
            case .engine: L("Ошибки движка nfqws и правил файрвола")
            case .telegram: L("Подключения прокси для Telegram")
            case .youtube: L("Проверки встроенного плеера")
            }
        }
    }

    @State private var source: Source = Source(rawValue: UserDefaults.standard.string(forKey: "journal") ?? "") ?? .zapret
    @Environment(AppModel.self) private var model
    @State private var clearing = false
    @State private var problemsOnly = false
    @State private var search = ""
    @State private var lines: [String] = []
    /// the days the user folded away: a journal of weeks is easier to look through by days
    @State private var collapsed: Set<String> = []
    @State private var prepared = false
    @State private var revision = 0

    private func resetJournal() {
        revision += 1
        collapsed = []
        lines = []
        days = []
        shown = []
        prepared = false
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Журнал", subtitle: "Что делал zapret и что пошло не так. Пригодится, если что-то сломалось.")
            QualityCard()
            EventFeed()
            HStack(spacing: 12) {
                Picker("Журнал", selection: $source) {
                    ForEach(Source.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Button {
                    problemsOnly.toggle()
                } label: {
                    Image(systemName: problemsOnly ? "exclamationmark.triangle.fill" : "exclamationmark.triangle")
                        .foregroundStyle(problemsOnly ? Color.orange : Color.secondary)
                }.buttonStyle(.plain).help("Только ошибки")
                TextField("Поиск", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Spacer()
                Button {
                    collapsed = collapsed.count < days.count ? Set(days.map(\.date)) : []
                } label: {
                    Image(systemName: collapsed.count < days.count ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                }
                .buttonStyle(.borderless)
                .help(collapsed.count < days.count ? "Свернуть все дни" : "Развернуть все дни")
                .disabled(shown.isEmpty || !search.isEmpty)
                Button {
                    let selected = source
                    if selected == .youtube {
                        do { try PlaybackLog.clear(); resetJournal() } catch { model.show(error.localizedDescription) }
                        return
                    }
                    clearing = true
                    Task {
                        let result = await Shell.run(["clear-log", selected.rawValue], root: true)
                        if result.ok {
                            if source == selected { resetJournal() }
                        } else if !result.err.contains("-128") {
                            model.show(result.err)
                        }
                        clearing = false
                    }
                } label: {
                    Label("Очистить", systemImage: "trash")
                }
                .buttonStyle(.borderless).disabled(lines.isEmpty || clearing)
                Button {
                    copy()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless).help("Скопировать")
                .disabled(shown.isEmpty)
                Button {
                    openInConsole()
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .buttonStyle(.borderless).help("Открыть в Консоли")
            }
            if source == .youtube {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.subtitle).sectionTitle()
                        Text("До остановки тест воспроизводит отдельное видео без звука и расходует трафик. Вкладки браузера не отслеживаются.").font(.caption)
                            .foregroundStyle(
                                .secondary
                            ).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        model.markStall()
                        model.show(L("Время зависания отмечено"))
                    } label: {
                        Label("Отметить сбой", systemImage: "flag")
                    }
                    .buttonStyle(PillButtonStyle(tint: .gray, size: .small)).fixedSize()
                    if model.playbackTest != nil { ProgressView().controlSize(.small) }
                    Button {
                        model.togglePlaybackTest()
                    } label: {
                        Text(model.playbackTest == nil ? "Начать тест" : "Остановить тест")
                    }.buttonStyle(PillButtonStyle(tint: Theme.glow, size: .small)).fixedSize()
                        .disabled(model.playbackTest == nil && (model.probingPlayback || model.check?.finished == false || model.deep?.finished == false))
                }
            } else {
                Text(source.subtitle).sectionTitle()
            }
            Card(padding: 0) {
                if shown.isEmpty {
                    Text(search.isEmpty ? "Записей пока нет" : "Ничего не нашлось")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(days) { day in
                            JournalDay(
                                day: day,
                                open: search.isEmpty ? !collapsed.contains(day.date) : true,
                                toggle: {
                                    withAnimation(Theme.spring) {
                                        if collapsed.contains(day.date) { collapsed.remove(day.date) } else { collapsed.insert(day.date) }
                                    }
                                })
                        }
                    }
                    .padding(.vertical, 6)
                    .textSelection(.enabled)
                }
            }
        }
        .task(id: Filter(lines: lines, search: search, problems: problemsOnly)) {
            let generation = revision
            let filter = Filter(lines: lines, search: search, problems: problemsOnly)
            let (matches, groups) = await Task.detached(priority: .userInitiated) {
                let found = Array(
                    filter.lines.reversed().lazy.filter {
                        (filter.search.isEmpty || $0.localizedCaseInsensitiveContains(filter.search)) && (!filter.problems || JournalLine.problem($0))
                    }.prefix(1000))
                return (found, Self.days(found))
            }.value
            guard !Task.isCancelled, generation == revision, filter.search == search else { return }
            shown = matches
            days = groups
            if !prepared, !groups.isEmpty {
                prepared = true
                collapsed = Set(groups.dropFirst().map(\.date))
            }
        }
        .onChange(of: source) { _, s in
            UserDefaults.standard.set(s.rawValue, forKey: "journal")
            resetJournal()
        }
        // live while the page is open
        .task(id: revision) {
            let generation = revision
            let path = source.path
            var previous: Date?
            while !Task.isCancelled {
                let stamp = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
                if stamp != previous {
                    let fresh = await Task.detached(priority: .utility) { Self.tail(path) }.value
                    guard !Task.isCancelled, generation == revision else { return }
                    if lines != fresh { lines = fresh }
                    previous = stamp
                }
                try? await Task.sleep(for: .seconds(model.economical ? 8 : 3))
            }
        }
    }

    /// newest first, at most 1000 lines
    private struct Filter: Equatable, Sendable {
        let lines: [String]
        let search: String
        let problems: Bool
    }
    @State private var shown: [String] = []

    /// the lines of the journal by days, newest first
    @State private var days: [Day] = []

    struct Day: Identifiable {
        /// 2026-12-09; empty for a line without a time
        let date: String
        var lines: [Line] = []
        var id: String { date }
    }

    struct Line {
        /// 14:11:03; empty when the line has no time
        let time: String
        let text: String
        var count = 1
    }

    /// "2026-12-09 14:11:03 start nfqws general": the date, the time and the rest
    nonisolated static func split(_ line: String) -> Line {
        guard line.count > 20, line.range(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d "#, options: .regularExpression) != nil else {
            return Line(time: "", text: line)
        }
        return Line(time: String(line.dropFirst(11).prefix(8)), text: String(line.dropFirst(20)))
    }

    nonisolated static func days(_ lines: [String]) -> [Day] {
        var out: [Day] = []
        for line in lines {
            let l = split(line)
            let date = line.count > 20 ? String(line.prefix(10)) : ""
            let key = date.range(of: #"^\d{4}-\d\d-\d\d$"#, options: .regularExpression) != nil ? date : ""
            if out.last?.date != key { out.append(Day(date: key)) }
            if out.last?.lines.last?.text == l.text {
                let i = out[out.count - 1].lines.count - 1
                out[out.count - 1].lines[i].count += 1
            } else {
                out[out.count - 1].lines.append(l)
            }
        }
        return out
    }

    /// «Сегодня», «Вчера», then the date in words
    nonisolated static func dayTitle(_ date: String) -> String {
        guard !date.isEmpty, let day = Self.date(date) else { return L("Без даты") }
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return L("Сегодня") }
        if calendar.isDateInYesterday(day) { return L("Вчера") }
        return day.formatted(.dateTime.day().month(.wide).year())
    }

    nonisolated static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// the end of a log: the scripts keep them under a megabyte, the last 256 KB are enough
    nonisolated static func tail(_ path: String) -> [String] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        // Include the preceding byte so a complete first line survives a boundary at a newline.
        let from = size > 262_145 ? size - 262_145 : 0
        try? h.seek(toOffset: from)
        let data = (try? h.readToEnd()) ?? Data()
        var lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        if size > 262_144 { lines.removeFirst() }
        return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(shown.reversed().joined(separator: "\n"), forType: .string)
        AppModel.shared.show(L("Скопировано"))
    }

    private func openInConsole() {
        NSWorkspace.shared.open(
            [URL(fileURLWithPath: source.path)],
            withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Console.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }
}

/// A day of the journal under its header: the day folded away, the time of every line next to it
private struct JournalDay: View {
    let day: JournalPage.Day
    let open: Bool
    let toggle: () -> Void
    @State private var hover = false

    var body: some View {
        LazyVStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                    Text(JournalPage.dayTitle(day.date)).font(.system(size: 12, weight: .semibold, design: .rounded))
                    if day.date.count == 10 { Text(day.date).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary) }
                    Spacer(minLength: 8)
                    Text("\(day.lines.count)").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(hover ? 0.04 : 0))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            if open {
                ForEach(Array(day.lines.enumerated()), id: \.offset) { i, line in
                    JournalLine(time: line.time, text: line.count > 1 ? "\(line.text)  ×\(line.count)" : line.text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .background(i % 2 == 1 ? Color.primary.opacity(0.03) : .clear)
                }
            }
            Divider().padding(.leading, 14)
        }
    }
}

/// "14:11:03 start nfqws general": the time dimmed, problems in red
private struct JournalLine: View {
    let time: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if !time.isEmpty {
                Text(time).foregroundStyle(.tertiary).frame(width: 60, alignment: .leading)
            }
            Text(text).foregroundStyle(Self.problem(text) ? AnyShapeStyle(Theme.bad) : AnyShapeStyle(.primary))
        }
        .font(.system(size: 11.5, design: .monospaced))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    nonisolated static func problem(_ text: String) -> Bool {
        let t = text.lowercased()
        return [
            "видео остановилось", "загрузка видео прервалась", "отметил зависание", "playback stalled", "interrupted", "marked a stall", "не удалось",
            "не запустился", "не работает", "недоступен", "error", "fail", "timeout", "timed out", "ошибк", "сбой", "не найдена",
        ].contains { t.contains($0) }
    }
}
