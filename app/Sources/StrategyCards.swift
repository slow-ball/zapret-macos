import SwiftUI

/// The adaptive strategy, on its own: one ladder of our tricks, every site climbs it to the one that works
struct AdaptiveCard: View {
    @Environment(AppModel.self) private var model
    /// false on the page of the adaptive strategy, which tells it in its own words
    var describe = true

    var body: some View {
        let on = model.status.strategy == Strategy.adaptive.name
        HStack(spacing: 14) {
            IconTile(
                symbol: "point.3.connected.trianglepath.dotted",
                gradient: LinearGradient(colors: Theme.auroraColors, startPoint: .topLeading, endPoint: .bottomTrailing), size: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Адаптивная").font(.system(size: 17, weight: .bold, design: .rounded))
                    KindBadge(kind: Strategy.adaptiveKind)
                }
                if describe {
                    Text("Своя для каждого сайта: движок переключает сайт, если провайдер его оборвал или замедлил, и запоминает лучший приём.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if on, model.status.ladder > 0 {
                    Text("Свой приём уже у сайтов: \(model.status.ladder)").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ok)
                }
            }
            Spacer(minLength: 8)
            StrategyTools(strategy: .adaptive)
            if on {
                DoneBadge(text: "Включена")
            } else {
                Button("Включить") { Task { await model.start(Strategy.adaptive) } }
                    .buttonStyle(PillButtonStyle(tint: Theme.glow))
                    .disabled(model.busy)
            }
        }
        .padding(16)
        .glassCard()
    }
}

/// When no strategy helps: hundreds of options of the engine for one site
struct DeepCard: View {
    @Environment(AppModel.self) private var model
    @State private var site = "www.youtube.com"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                IconTile(
                    symbol: "scope", gradient: LinearGradient(colors: [Theme.glow.opacity(0.8), Theme.glow], startPoint: .top, endPoint: .bottom), size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ничего не помогло?").font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(
                        "Глубокий подбор переберёт сотни вариантов для одного сайта, и найденный будет работать для него. 5–15 минут, остальной интернет работает как обычно."
                    )
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let run = model.deep, !run.finished {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(run.total > 0 ? "Проверено вариантов: \(run.tested) из \(run.total)" : "Проверено вариантов: \(run.tested)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    if run.total > 0 {
                        ProgressView(value: Double(run.tested), total: Double(run.total)).frame(maxWidth: 160)
                    }
                    Spacer()
                    if model.deepJob != nil {
                        Button("Отменить") { model.cancelDeep() }
                            .buttonStyle(PillButtonStyle(tint: .gray, size: .small))
                    }
                }
                if !run.option.isEmpty {
                    Text(run.option).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                HStack {
                    TextField("сайт", text: $site).textFieldStyle(.roundedBorder)
                    Button("Глубокий подбор") { Task { await model.runDeep(site) } }
                        .buttonStyle(PillButtonStyle(tint: Theme.glow))
                        .disabled(site.isEmpty || model.check?.finished == false)
                }
                if let run = model.deep { result(run) }
            }
        }
        .padding(16)
        .glassCard()
        .animation(Theme.spring, value: model.deep)
    }

    @ViewBuilder private func result(_ run: DeepRun) -> some View {
        if run.cancelled {
            Label("Глубокий подбор отменён", systemImage: "xmark.circle").foregroundStyle(.secondary).font(.system(size: 13))
        } else if let e = run.error {
            Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn).font(.system(size: 13))
        } else if let s = run.strategy {
            Label("Найдено: «\(s)» теперь работает для \(run.site)", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.ok)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
        } else if run.reason == "open" {
            Label("\(run.site) открывается и без обхода — дело не в провайдере", systemImage: "info.circle.fill")
                .foregroundStyle(.secondary).font(.system(size: 13))
        } else {
            Label(
                "Ничего не нашлось: провайдер режет этот сайт так, что подмена пакетов не помогает. Можно сообщить о проблеме в «Проверке».",
                systemImage: "xmark.circle.fill"
            ).foregroundStyle(Theme.bad).font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
