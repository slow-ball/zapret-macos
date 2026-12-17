import SwiftUI
import UniformTypeIdentifiers

struct Activity: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let text: String
}

struct Measurement: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    let result: CheckResult
    let excluded: String
}

enum LocalRecord {
    static func load<T: Decodable>(_ key: String, as type: T.Type) -> [T] {
        guard let data = UserDefaults.standard.data(forKey: "local." + key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
    static func save<T: Encodable>(_ items: [T], _ key: String) {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: "local." + key) }
    }
}

struct Surface: ViewModifier {
    let hover: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content.background(Color.primary.opacity(hover ? 0.07 : 0.045), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct EventFeed: View {
    @Environment(AppModel.self) private var model
    @State private var more = false
    var body: some View {
        if !model.events.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("События").font(.headline)
                        Spacer()
                        if model.events.count > 4 {
                            Button {
                                more.toggle()
                            } label: {
                                Image(systemName: more ? "chevron.up" : "chevron.down").frame(width: 32, height: 24)
                            }.buttonStyle(.plain)
                        }
                        Button {
                            model.events = []; LocalRecord.save(model.events, "events")
                        } label: {
                            Image(systemName: "trash")
                        }.buttonStyle(.plain).help("Очистить события")
                    }
                    ForEach(model.events.prefix(more ? 100 : 4)) { e in
                        HStack(spacing: 12) {
                            Text(e.date, format: .dateTime.day().month().hour().minute()).monospacedDigit().foregroundStyle(.secondary)
                            Circle().fill(Theme.glow).frame(width: 5, height: 5)
                            Text(e.text).lineLimit(2)
                        }.font(.callout)
                    }
                }
            }
        }
    }
}

struct CheckComparison: View {
    @Environment(AppModel.self) private var model
    @State private var selected: UUID?
    @State private var limit = 8
    var body: some View {
        if !model.measurements.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("Дата"); Text("Стратегия"); Text("Адреса"); Text("Видео"); Text("UDP"); Text("TLS"); Text("Страница")
                }.foregroundStyle(.secondary)
                ForEach(model.measurements.prefix(limit)) { row in
                    let r = row.result
                    GridRow {
                        Text(row.date, format: .dateTime.day().month(.twoDigits).hour().minute())
                        Text(Strategy(name: r.name).title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.pass == "0/0" ? "—" : r.pass)
                        mark(r.media == "unknown" ? nil : r.media == "played")
                        mark(r.voiceTested ? r.voice : nil)
                        mark(r.tlsTested ? r.tls12 : nil)
                        Text(r.kbps > 0 ? speedText(r.kbps) : "—")
                    }.contentShape(Rectangle()).onTapGesture { selected = selected == row.id ? nil : row.id }
                    if selected == row.id {
                        VStack(alignment: .leading) {
                            if !row.excluded.isEmpty { Text("VPN · " + row.excluded) }
                            if r.pass == "0/0" { Text("Не удалось запустить стратегию") }
                            ProbeDetails(result: r, excluded: row.excluded)
                        }.padding(10).glassCard().gridCellColumns(7)
                    }
                }
            }.font(.caption.monospacedDigit())
            if model.measurements.count > limit { Button("Показать ещё") { limit += 12 }.buttonStyle(.plain) }
        }
    }
    private func mark(_ ok: Bool?) -> some View {
        Image(systemName: ok == nil ? "minus" : ok == true ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(ok == nil ? Color.secondary : ok == true ? Theme.ok : Theme.bad)
    }
}

struct NextFix: View {
    @Environment(AppModel.self) private var model
    private var suggestion: (String, String)? {
        if model.offline { return (L("Нет подключения к сети"), "network") }
        let status = model.status
        if status.vpn && !status.vpnKeep { return (L("VPN активен · проверка может быть неточной"), "vpn") }
        if !status.running && status.installed { return (L("zapret остановлен"), "start") }
        if status.telegram && (!status.telegramRunning || !status.telegramReachable) { return (L("Прокси Telegram не отвечает"), "telegram") }
        let items = model.diagnostics.flatMap(\.items).filter { $0.fix != nil }
        guard let item = items.first(where: { $0.kind == .bad }) ?? items.first(where: { $0.kind == .warn }), let code = item.fix else { return nil }
        return (sentenceCapitalized(item.text), code)
    }
    var body: some View {
        if !model.diagRunning, let (message, code) = suggestion {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warn)
                    Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(code == "network" ? L("Настройки сети") : AppModel.fixTitle(code)) {
                        if code == "network" {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
                        } else {
                            Task { await model.applyFix(code) }
                        }
                    }.buttonStyle(PillButtonStyle(tint: Theme.glow, size: .small)).disabled(model.busy || model.check?.finished == false)
                }
            }
        }
    }
}
