import SwiftUI

struct StrategiesPage: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    /// the lists the user folded away: with hundreds of strategies the needed one is easier to find
    @State private var collapsed: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            PageHeader(
                title: "Стратегии",
                subtitle: "Способы, которыми zapret обходит замедление. Какой работает у вашего провайдера, проще всего узнать автоподбором.")
            autopick
            let pinned = model.favoriteStrategies.filter { $0.matches(search) }
            if !pinned.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Избранное", systemImage: "star.fill").font(.system(size: 18, weight: .bold, design: .rounded))
                    Card(padding: 6) {
                        LazyVStack(spacing: 0) {
                            ForEach(pinned) { s in
                                StrategyRow(strategy: s, result: model.check?.results.first { $0.name == s.name })
                                    .draggable(s.name)
                                    .dropDestination(for: String.self) { names, _ in
                                        guard names.count == 1, let source = names.first else { return false }
                                        return withAnimation(Theme.spring) { model.moveFavorite(source, to: s.name) }
                                    }
                                if s.name != pinned.last?.name { Divider().padding(.leading, 12) }
                            }
                        }
                    }
                }
            }
            AdaptiveCard()
            RecentChecks()
            if let run = model.check { CheckCard(run: run, cancel: model.checkJob.map { job in { job.cancel() } }) }
            DeepCard()
            CustomCard()
            HStack {
                Text("Все стратегии").font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                TextField("Поиск", text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            group("Windows", "Стратегии Windows-версии от Flowseal")
            group("macOS", "Свои: разбиение пакетов и фейки; и найденные глубоким подбором")
            customGroup
        }
        .task {
            await model.refreshStrategies()
            await model.refreshCustom()
        }
    }

    private var autopick: some View {
        HStack(spacing: 18) {
            Image(systemName: "wand.and.stars").font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("Автоподбор").font(.system(size: 20, weight: .heavy, design: .rounded))
                Text("Сначала проверит знакомые стратегии. Запустит короткое видео YouTube без звука и проверит голос Discord.")
                    .font(.system(size: 12)).opacity(0.85).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            Spacer(minLength: 8)
            // the quick one and the full one, both clearly buttons: the full check is what helps when the
            // quick one stopped at a strategy that works but not best
            VStack(spacing: 8) {
                Button {
                    Task { await model.runCheck() }
                } label: {
                    Label("Подобрать", systemImage: "sparkles").frame(minWidth: 160)
                }
                .buttonStyle(PillButtonStyle(tint: .white.opacity(0.95), text: Theme.glow))
                Button {
                    Task { await model.runCheck(all: true) }
                } label: {
                    Label("Проверить все \(model.strategies.isEmpty ? 38 : model.strategies.count)", systemImage: "list.bullet")
                        .frame(minWidth: 160)
                }
                .buttonStyle(PillButtonStyle(tint: .white.opacity(0.22), text: .white))
                .overlay(Capsule().strokeBorder(.white.opacity(0.55), lineWidth: 1))
                Text("выберет самую быструю").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
            .disabled(model.check?.finished == false)
        }
        .padding(20)
        .background(Theme.aurora, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.glow.opacity(0.3), radius: 18, y: 8)
    }

    private func group(_ kind: String, _ subtitle: LocalizedStringKey) -> some View {
        let items = model.strategies.filter {
            $0.kind == kind && !isCustom($0.name) && $0.matches(search)
        }
        return section(kind, badge: kind, subtitle, count: items.count) {
            ForEach(items) { s in
                StrategyRow(strategy: s, result: model.check?.results.first { $0.name == s.name })
                if s != items.last { Divider().padding(.leading, 12) }
            }
        }
    }

    /// the user's own strategies, from the list the script keeps of them: the engine's list has them
    /// too, and the page shows them apart, so a new one is never lost among the hundreds
    private var customGroup: some View {
        let items = model.custom.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return section("custom", badge: L("Свои"), "Добавленные вручную, из файла, ссылки или .bat", count: items.count) {
            ForEach(items) { c in
                StrategyRow(strategy: Strategy(name: c.name), result: model.check?.results.first { $0.name == c.name }, subtitle: c.options)
                if c != items.last { Divider().padding(.leading, 12) }
            }
        }
    }

    private func isCustom(_ name: String) -> Bool { model.custom.contains { $0.name == name } }

    /// a list under a folding header: the chevron and the number of strategies in it
    private func section<Rows: View>(
        _ key: String, badge: String, _ subtitle: LocalizedStringKey, count: Int, @ViewBuilder rows: () -> Rows
    ) -> some View {
        let open = search.isEmpty ? !collapsed.contains(key) : true
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(Theme.spring) {
                    if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    KindBadge(kind: badge)
                    Text(subtitle).sectionTitle()
                    Spacer(minLength: 8)
                    Text("\(count)").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!search.isEmpty)
            .help(open ? "Свернуть список" : "Развернуть список")
            if open {
                Card(padding: 6) {
                    LazyVStack(spacing: 0) { rows() }
                }
            }
        }
        .animation(Theme.spring, value: open)
    }
}
