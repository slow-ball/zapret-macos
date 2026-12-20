import SwiftUI

struct WeeklyResult: Identifiable {
    let id: String
    let runs, failures, speed: Int
    var percent: Int { Int((100 * Double(runs - failures) / Double(max(1, runs))).rounded()) }
    static func summarize(_ samples: [Measurement], now: Date = Date()) -> [Self] {
        let recent = samples.filter { now.timeIntervalSince($0.date) >= 0 && now.timeIntervalSince($0.date) < 604800 && $0.excluded.isEmpty }
        return Dictionary(grouping: recent, by: { $0.result.name }).map { name, rows in
            let speeds = rows.map(\.result.kbps).filter { $0 > 0 }
            return Self(
                id: name, runs: rows.count, failures: rows.filter { !$0.result.ok }.count,
                speed: speeds.reduce(0, +) / max(1, speeds.count))
        }.sorted { $0.runs == $1.runs ? $0.id < $1.id : $0.runs > $1.runs }
    }
}

struct WeeklyStats: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let rows = WeeklyResult.summarize(model.measurements)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Проверки за 7 дней").font(.headline)
                ForEach(rows) { row in
                    HStack {
                        Text(Strategy(name: row.id).title).lineLimit(1)
                        Spacer()
                        Text(row.speed > 0 ? speedText(row.speed) : "—").foregroundStyle(.secondary)
                        Text("\(row.percent)%").frame(width: 54, alignment: .trailing)
                        Text("Сбоев \(row.failures) из \(row.runs)").foregroundStyle(.secondary).frame(minWidth: 115, alignment: .trailing)
                    }.font(.callout.monospacedDigit())
                }
                Text("Средняя скорость загрузки и доля успешных проверок без VPN.").font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 8)
        }
    }
}

extension AppModel {
    var connectionAdvice: String? {
        if !statusConfirmed { return L("Нет ответа от движка. Повторите проверку состояния.") }
        if offline { return L("Нет подключения к сети") }
        if status.vpn { return L("VPN может влиять на результаты проверки") }
        if !status.running || videoTask != nil { return nil }
        if pageOutcome == .limited { return L("YouTube ограничил запросы. Повторите проверку через минуту.") }
        if youtube.isOK && ["failed", "stalled"].contains(mediaState) {
            return L("Сайт доступен, но видео не загрузилось. Проверьте видеопоток ниже.")
        }
        if discord.isOK && voice == .fail { return L("Чат доступен. Для проверки голоса попробуйте другую сеть.") }
        if youtube == .fail || discord == .fail { return L("Сравните результаты с другой стратегией во вкладке «Стратегии».") }
        return nil
    }
}
