import SwiftUI

/// The panel under the menu bar icon: the most used things, one click away
struct MenuPanel: View {
    @Environment(AppModel.self) private var model
    @State private var favoritesOpen = false
    @State private var strategiesOpen = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.installed {
                hero
                if model.status.vpn { vpnNote }
                HStack(spacing: 6) {
                    HealthPill(
                        title: "YouTube", symbol: "play.rectangle.fill", state: model.youtubeDisplay,
                        caution: model.youtube.isOK && model.mediaState == "unknown")
                    HealthPill(title: "Discord", symbol: "bubble.left.and.bubble.right.fill", state: model.discord)
                    HealthPill(title: "Голос Discord", symbol: "waveform", state: model.voice.isOK ? .ok(L("UDP доступен")) : model.voice)
                }
                if model.offline || model.pageOutcome == .limited || (model.youtube.isOK && model.youtubeDisplay == .fail) {
                    Text(model.playbackText).font(.caption).foregroundStyle(.secondary)
                } else if model.youtube == .fail || model.discord == .fail || model.voice == .fail {
                    let reason =
                        model.youtube == .fail && model.discord == .fail
                        ? L("Нет связи с YouTube и Discord")
                        : model.youtube == .fail
                            ? L("Не загрузилась страница YouTube") : model.discord == .fail ? L("Discord не отвечает") : L("Нет ответа от голосового сервера")
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    strategyMenu
                    if !model.favoriteStrategies.isEmpty {
                        Button {
                            favoritesOpen.toggle()
                        } label: {
                            Image(systemName: "star.fill").foregroundStyle(Theme.glow).frame(width: 48, height: 48)
                                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Избранное").accessibilityLabel("Избранное")
                            .popover(isPresented: $favoritesOpen, arrowEdge: .trailing) { StrategyPicker(favorites: true).environment(model) }
                    }
                }
                telegramRow
                dnsRow
                actions
            } else {
                InstallCard()
            }
        }
        .padding(16)
        .frame(width: 344)
        .background {
            AccentGlow(active: model.status.running)
                .clipShape(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        }
        .background(RoundedPanel(radius: Theme.panelRadius))
        .overlay(alignment: .bottom) {
            if let t = model.toast { Toast(text: t).padding(.bottom, 8) }
        }
        .animation(Theme.spring, value: model.toast)
        .onAppear {
            model.startPolling("MenuPanel")
            Task { await model.checkHealth() }
            Task { await model.refreshDNS() }
            // the list of strategies too: the panel shows the running one by name, and the list may
            // not be loaded yet when the panel opens for the first time
        }
        .onDisappear { model.stopPolling("MenuPanel") }
        .task { await model.refreshStrategies() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            LogoMark(size: 18)
            Text("zapret").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.primary)
            if model.updateAvailable {
                Text("обновление").font(.system(size: 10, weight: .bold, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.aurora, in: Capsule()).foregroundStyle(.white)
            }
            Spacer()
            if model.installed {
                Button {
                    Task { await model.recheckServices() }
                } label: {
                    ZStack {
                        if model.videoTask != nil { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    }.frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.videoTask != nil || model.offline || model.check?.finished == false || model.deep?.finished == false)
                .help("Проверить YouTube, Discord и голос Discord")
                .accessibilityLabel("Проверить ещё раз")
            }
            Button {
                open(.home)
            } label: {
                Image(systemName: "macwindow")
            }
            .buttonStyle(.borderless).help("Открыть zapret")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless).help("Закрыть приложение (zapret продолжит работать)")
        }
        .foregroundStyle(.secondary)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            PowerButton(on: model.status.running, busy: model.busy, size: 72) {
                Task { await model.toggle() }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(!model.statusConfirmed ? "Нет данных" : model.status.running ? "Работает" : "Остановлен")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .contentTransition(.interpolate)
                if let s = model.current {
                    HStack(spacing: 6) {
                        Text(s.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        KindBadge(kind: s.kind)
                    }
                }
                Text(scopeText).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .animation(Theme.spring, value: model.status.running)
    }

    private var scopeText: String {
        let scope = ["all": L("Все сайты"), "smart": L("Умный режим"), "lists": L("По спискам")][model.status.scope] ?? ""
        return model.status.game == "off" ? scope : scope + L(" · игры")
    }

    private var vpnNote: some View {
        Label("Включён VPN — трафик идёт через него", systemImage: "network.badge.shield.half.filled")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.warn)
    }

    private var strategyMenu: some View {
        Button {
            strategiesOpen.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Theme.aurora)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Стратегия").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(model.current?.title ?? "—").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                if let s = model.current { KindBadge(kind: s.kind) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $strategiesOpen, arrowEdge: .trailing) { StrategyPicker(favorites: false).environment(model) }
    }

    /// the Telegram proxy in one click
    private var telegramRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.67, blue: 0.94), Color(red: 0.13, green: 0.53, blue: 0.86)],
                        startPoint: .top, endPoint: .bottom))
                Image(systemName: "paperplane.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).offset(x: -0.5, y: 0.5)
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text("Telegram").font(.system(size: 13, weight: .semibold))
                    if !model.telegramBusy && (model.status.telegramState == .connected || model.status.telegramState == .ready) {
                        Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Theme.ok).frame(width: 14, height: 14)
                            .background(Theme.ok.opacity(0.15), in: Circle()).accessibilityHidden(true)
                    }
                }
                Text(model.status.telegramState == .connected ? L("Подключено") : model.status.telegramState.title)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer()
            if model.telegramBusy {
                ProgressView().controlSize(.small)
            } else if model.status.telegramState == .unreachable {
                Button("Исправить") { Task { await model.restartTelegram() } }
                    .buttonStyle(PillButtonStyle(tint: Theme.warn, size: .small))
                    .fixedSize()
                    .help("Свежий список посредников и перезапуск прокси")
            } else if model.status.telegramState == .ready {
                Button(model.shouldOpenTelegram ? "Открыть" : "Подключить") {
                    Task { await model.connectTelegramFully() }
                }
                .buttonStyle(PillButtonStyle(tint: Theme.telegram, size: .small))
                .fixedSize()
                .help(model.shouldOpenTelegram ? "Открыть Telegram" : "Добавляет прокси в Telegram Desktop")
            } else if model.status.telegramState != .connected {
                Button(model.status.telegramRunning ? "Подключить" : "Включить") {
                    Task { await model.connectTelegramFully() }
                }
                .buttonStyle(PillButtonStyle(tint: Theme.telegram, size: .small))
                .fixedSize()
                .help("Включает прокси, если он выключен, и добавляет его в Telegram Desktop")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
    }

    /// the DNS for neural networks: the one that works, and a menu to pick another
    private var dnsRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Theme.lagoon.opacity(0.8), Theme.lagoon], startPoint: .top, endPoint: .bottom))
                Image(systemName: "sparkles").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Нейросети").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(dnsState).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer()
            if model.dnsPending != nil {
                Button("Настройки") { model.openProfiles() }
                    .buttonStyle(PillButtonStyle(tint: .gray, size: .small)).fixedSize()
                    .help("Подтвердите профиль в Системных настройках: двойной щелчок по нему → «Установить».")
            } else {
                Menu {
                    DNSChoices()
                } label: {
                    PillMenuLabel(text: dnsShort(model.dns))
                }
                .plainMenu()
                .disabled(model.busy)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous))
    }

    private func dnsName(_ id: String) -> String {
        DNSProvider(rawValue: id)?.name ?? L("Выкл")
    }

    /// the pill is narrow: the names without "DNS"
    private func dnsShort(_ id: String) -> String {
        id == DNSProvider.webshift.rawValue ? "WebShift" : dnsName(id)
    }

    private var dnsState: String {
        if let p = model.dnsPending { return L("ждёт подтверждения: \(dnsName(p))") }
        return model.dns.isEmpty ? L("DNS для них выключен") : L("через \(dnsName(model.dns))")
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                open(.strategies)
                Task { await model.runCheck() }
            } label: {
                Label("Подобрать", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(tint: Theme.glow, size: .large))
            Button {
                open(.diagnostics)
            } label: {
                Label("Диагностика", systemImage: "stethoscope").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(tint: .gray, size: .large))
        }
    }

    private func open(_ page: Page) {
        UserDefaults.standard.set(page.rawValue, forKey: "page")
        NotificationCenter.default.post(name: .openPage, object: page.rawValue)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct InstallCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    LogoMark(size: 22)
                    Text("zapret ещё не установлен").font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                Text("Понадобится пароль от мака, установка займёт около минуты.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if model.installing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small); Text("Устанавливаю…").font(.system(size: 12))
                    }
                } else {
                    Button("Установить") { Task { await model.installZapret() } }
                        .buttonStyle(.borderedProminent).tint(Theme.glow)
                }
                if let e = model.installError {
                    Text(e).font(.system(size: 11)).foregroundStyle(Theme.bad)
                }
            }
        }
    }
}

extension Notification.Name {
    static let openPage = Notification.Name("zapret.openPage")
    static let recheck = Notification.Name("zapret.recheck")
}

private struct StrategyPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let favorites: Bool
    @State private var hovered: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(favorites ? "Избранное" : "Стратегия").font(.headline)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Закрыть")
            }.padding(.leading, 16).padding(.trailing, 8).frame(height: 42)
            TextField("Поиск", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal, 10).padding(.bottom, 6)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if favorites {
                        ForEach(model.favoriteStrategies.filter { $0.matches(query) }) { row($0) }
                    } else {
                        if Strategy.adaptive.matches(query) { row(Strategy.adaptive) }
                        group("Windows-версия", model.strategies.filter { $0.isWindows })
                        group("macOS — свои и найденные", model.localMenuStrategies)
                    }
                }.padding(6)
            }.frame(height: favorites ? CGFloat(min(8, max(1, model.favoriteStrategies.count)) * 34 + 10) : 292)
        }.frame(width: 284)
    }
    @ViewBuilder private func group(_ title: LocalizedStringKey, _ entries: [Strategy]) -> some View {
        let entries = entries.filter { $0.matches(query) }
        if !entries.isEmpty {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary).padding(.leading, 9).padding(.top, 8)
            ForEach(entries) { row($0) }
        }
    }
    private func row(_ s: Strategy) -> some View {
        let active = s.name == model.status.strategy
        return Button {
            dismiss()
            if !active || !model.status.running { Task { await model.start(s) } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Theme.glow).opacity(active ? 1 : 0).frame(width: 14)
                Text(s.title).lineLimit(1)
                Spacer()
            }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                .background(Color.primary.opacity(hovered == s.name ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).help(s.title)
            .disabled(model.busy || model.check?.finished == false || model.deep?.finished == false)
            .onHover { inside in if inside { hovered = s.name } else if hovered == s.name { hovered = nil } }
    }
}
