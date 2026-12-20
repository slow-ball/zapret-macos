import SwiftUI

struct RecentChecks: View {
    @Environment(AppModel.self) private var model
    @State private var previous = ""
    @State private var lines: [String] = []
    @State private var expanded = false
    var body: some View {
        HStack(alignment: .top) {
            if !lines.isEmpty || !model.measurements.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Button {
                        withAnimation(Theme.spring) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "chevron.right").font(.caption.bold()).rotationEffect(.degrees(expanded ? 90 : 0))
                            Text("История проверок")
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if expanded {
                        WeeklyStats()
                        CheckComparison()
                        if !lines.isEmpty {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            if !previous.isEmpty, previous != model.status.strategy, let s = model.strategies.first(where: { $0.name == previous }) {
                Button {
                    Task { await model.start(s) }
                } label: {
                    Label(s.title, systemImage: "arrow.uturn.backward")
                }.buttonStyle(PillButtonStyle(tint: .gray, size: .small)).disabled(model.busy || model.check?.finished == false)
            }
        }.task(id: model.status.strategy + String(model.check?.finished ?? true)) {
            let root = URL(fileURLWithPath: Shell.script).deletingLastPathComponent()
            previous = (try? String(contentsOf: root.appendingPathComponent("previous-strategy"), encoding: .utf8))?.trimmingCharacters(in: .newlines) ?? ""
            let raw = (try? String(contentsOf: root.appendingPathComponent("check/history.tsv"), encoding: .utf8)) ?? ""
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let earliest = model.measurements.map(\.date).min()
            lines = raw.split(separator: "\n").suffix(5).reversed().compactMap { row in
                let f = row.components(separatedBy: "\t")
                guard f.count >= 5, let speed = Int(f[4]) else { return nil }
                if let earliest, let date = formatter.date(from: f[0]), date >= earliest.addingTimeInterval(-15) { return nil }
                return String(f[0].prefix(16)) + "   " + Strategy(name: f[2]).title + "   " + (f[2] == "-" ? "×" : speedText(speed))
            }
        }
    }
}

struct ProbeDetails: View {
    let result: CheckResult
    let excluded: String
    private func address(_ title: String, _ host: String) -> some View {
        let skipped = excluded.split(separator: " ").contains(Substring(host))
        let ok = skipped ? nil : result.passed?.contains(host)
        return Label {
            Text(title)
        } icon: {
            Image(systemName: ok == nil ? "minus.circle" : ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok == nil ? Color.secondary : ok == true ? Theme.ok : Theme.bad)
        }.frame(maxWidth: .infinity, alignment: .leading).help(host)
    }
    var body: some View {
        if result.pass != "0/0" {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    address(L("Страница YouTube"), "www.youtube.com"); address(L("Обложки YouTube"), "i.ytimg.com")
                }
                HStack {
                    address(L("Сервер Google Video"), "redirector.googlevideo.com"); address("Discord", "discord.com")
                }
                Divider()
                HStack(spacing: 14) {
                    Text(
                        "YouTube · "
                            + (result.media == "played"
                                ? L("Видео воспроизводится") : result.media == "unknown" ? L("Нет данных о видео") : L("Загрузка видео прервалась")))
                    Spacer()
                    if result.kbps > 0 { Text(speedText(result.kbps)).monospacedDigit().help("Скорость загрузки страницы YouTube") }
                    if result.voiceTested { Text(L("Голос Discord") + (result.voice ? " ✓" : " ✗")) }
                    if result.tlsTested { Text(result.tls12 ? "TLS 1.2 ✓" : "TLS 1.2 ✗") }
                }.foregroundStyle(.secondary)
            }.font(.caption)
        }
    }
}
