import SwiftUI

struct StrategyRow: View {
    @Environment(AppModel.self) private var model
    let strategy: Strategy
    let result: CheckResult?
    /// the options of one of the user's own strategies, under its name
    var subtitle: String? = nil
    @State private var hover = false

    var body: some View {
        let current = strategy.name == model.status.strategy
        HStack(spacing: 4) {
            Button {
                Task { await model.start(strategy) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: current ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(current ? AnyShapeStyle(Theme.aurora) : AnyShapeStyle(.tertiary))
                        .font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strategy.title).font(.system(size: 13, weight: current ? .semibold : .regular))
                        if let subtitle {
                            Text(subtitle).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    if let r = result {
                        if r.ok {
                            if r.voiceTested {
                                Image(systemName: r.voice ? "waveform" : "waveform.slash")
                                    .foregroundStyle(r.voice ? Theme.ok : Color.secondary).help(
                                        r.voice ? "Голос в Discord работает" : "Голос в Discord не работает")
                            }
                            Text(speedText(r.kbps)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        } else {
                            Text(r.pass.isEmpty ? L("не работает") : r.pass).font(.system(size: 12)).foregroundStyle(Theme.bad)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    hover && Snapshot.folder == nil ? Color.primary.opacity(0.05) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            StrategyTools(strategy: strategy)
        }
    }
}

struct StrategyTools: View {
    @State private var hovered = false
    @State private var starHover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let strategy: Strategy
    init(strategy: Strategy, star: Bool = false, speed: Bool = false) {
        self.strategy = strategy
        _starHover = State(initialValue: star)
        _hovered = State(initialValue: speed)
    }
    var body: some View {
        let favorite = model.favorites.contains(strategy.name)
        HStack(spacing: 2) {
            Button {
                if favorite { model.favorites.remove(strategy.name) } else { model.favorites.insert(strategy.name) }
            } label: {
                Image(systemName: favorite ? "star.fill" : "star").foregroundStyle(favorite || starHover ? Color.orange : Color.secondary)
                    .scaleEffect(starHover && !reduceMotion ? 1.14 : 1)
                    .frame(width: 26, height: 28)
                    .background(Color.orange.opacity(starHover ? 0.1 : 0), in: Circle())
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.14), value: starHover)
            }.help("Избранное").onHover { starHover = $0 }
            Button {
                Task { await model.runCheck(one: strategy) }
            } label: {
                Image(systemName: "speedometer").frame(width: 28, height: 28)
                    .background(.primary.opacity(0.06), in: Circle())
            }.help("Проверить и вернуть текущую стратегию")
                .disabled(model.busy || model.check?.finished == false || model.deep?.finished == false)
                .foregroundStyle(hovered ? Theme.glow : Color.primary)
                .onHover { hovered = $0 }.animation(.easeOut(duration: 0.14), value: hovered)
        }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
    }
}
