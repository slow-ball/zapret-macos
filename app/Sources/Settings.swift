import SwiftUI

/// Settings in the manner of System Settings: grouped rows with colored icon tiles
struct SettingsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appTheme") private var theme = AppTheme.system
    @State private var hotkey = HotKey.enabled
    @State private var telegramSheet = false
    @State private var confirmUninstall = false
    @State private var confirmRollback = false
    @AppStorage("notify.outages") private var outages = true
    @AppStorage("notify.recovery") private var recovery = true
    @AppStorage("notify.updates") private var updates = true
    @AppStorage("chromeSignals") private var chromeSignals = false
    @AppStorage("pairedChecks") private var pairedChecks = false
    @State private var confirmPackRollback = false
    @State private var confirmReset = false

    var body: some View {
        let s = model.status
        LazyVStack(alignment: .leading, spacing: 26) {
            PageHeader(title: "Настройки")
            Card {
                HStack {
                    Label("Оформление", systemImage: "circle.lefthalf.filled").font(.headline)
                    Spacer()
                    Picker("Оформление", selection: $theme) {
                        Text("Системная").tag(AppTheme.system)
                        Text("Светлая").tag(AppTheme.light)
                        Text("Тёмная").tag(AppTheme.dark)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        .onChange(of: theme) { _, value in value.apply() }
                }
            }
            ArchiveControls(hotkey: $hotkey)
            SettingsGroup(title: "Запуск") {
                SettingsRow(
                    symbol: "power", tint: .green, title: "Запускать zapret при загрузке",
                    text: "Обход работает сразу после включения мака"
                ) {
                    toggle(s.autostart) { v in Task { await model.setAutostart(v) } }
                }
                SettingsRow(
                    symbol: "macwindow", tint: Theme.glow, title: "Открывать приложение при входе",
                    text: "Иконка в строке меню после перезагрузки"
                ) {
                    toggle(model.loginItem) { model.setLoginItem($0) }
                }
                SettingsRow(
                    symbol: "command", tint: .gray, title: "Горячая клавиша ⌃⌥Z",
                    text: "Включает и выключает zapret из любого приложения", last: true
                ) {
                    toggle(hotkey) { v in
                        HotKey.enabled = v; hotkey = v
                    }
                }
            }
            SettingsGroup(title: "Автоматически") {
                SettingsRow(
                    symbol: "arrow.triangle.2.circlepath", tint: .orange, title: "Автопочинка",
                    text: "Проверяет YouTube каждые 5 минут. В адаптивном режиме запоминает настройки для каждой сети."
                ) {
                    toggle(s.autofix) { v in Task { await model.setAutofix(v) } }
                        .help("Запоминает рабочие настройки каждой сети в авторежиме. Ручной выбор сохраняется.")
                }
                SettingsRow(
                    symbol: "arrow.down.circle", tint: Theme.lagoon, title: "Автообновление",
                    text: "Скачивает в активном окне и устанавливает при следующем запуске zapret"
                ) {
                    toggle(s.autoupdate) { v in Task { await model.setAutoupdate(v) } }
                }
                SettingsRow(
                    symbol: "square.stack.3d.down.forward.fill", tint: Theme.glow, title: "Свежие стратегии каждый день",
                    text: packText, last: true
                ) {
                    if s.packOn && model.previousPackAvailable {
                        Button {
                            confirmPackRollback = true
                        } label: {
                            Image(systemName: "arrow.uturn.backward.circle")
                        }
                        .buttonStyle(.plain).help("Вернуть предыдущий пакет")
                        .confirmationDialog("Вернуть предыдущий пакет", isPresented: $confirmPackRollback) {
                            Button("Вернуть предыдущий пакет") { Task { await model.rollbackPack() } }
                        }
                    }
                    toggle(s.packOn) { v in Task { await model.setPacks(v) } }
                        .help("Обновляет стратегии отдельно от приложения. Перед заменой проверяет их совместимость.")
                }
            }
            SettingsGroup(title: "Уведомления") {
                SettingsRow(symbol: "wifi.exclamationmark", tint: Theme.glow, title: "Сбои", text: "Остановка zapret и проблемы с YouTube", last: false) {
                    toggle(outages) { outages = $0 }
                }
                SettingsRow(symbol: "wifi", tint: Theme.glow, title: "Восстановление", text: "Соединение снова работает", last: false) {
                    toggle(recovery) { recovery = $0 }
                }
                SettingsRow(symbol: "arrow.down.circle", tint: Theme.glow, title: "Обновления", text: "Установлена новая версия", last: true) {
                    toggle(updates) { updates = $0 }
                }
            }
            SettingsGroup(title: "Эксперименты") {
                SettingsRow(
                    symbol: "waveform", tint: Theme.glow, title: "Воспроизведение в Chrome",
                    text: "Возможные паузы во всех вкладках. Только при питании от сети.", last: false
                ) { toggle(chromeSignals) { chromeSignals = $0 } }

                SettingsRow(
                    symbol: "speedometer", tint: Theme.glow, title: "Ускоренная проверка",
                    text: "Проверяет независимые адреса парами. Может повлиять на результаты.", last: true
                ) {
                    Toggle("", isOn: $pairedChecks).labelsHidden().toggleStyle(.switch)
                        .help("Проверяет два адреса одновременно. Для точных замеров на медленной сети лучше выключить.")
                }
            }
            SettingsGroup(title: "Сеть") {
                SettingsRow(
                    symbol: "network.badge.shield.half.filled", tint: Theme.warn, title: "Работать при включённом VPN",
                    text: "Для VPN, который пускает российские сайты напрямую: остальное идёт через тоннель, а zapret обходит замедление",
                    last: true
                ) {
                    toggle(s.vpnKeep) { v in Task { await model.setVPNKeep(v) } }
                        .help("Оставляет zapret включённым при подключении VPN. Полезно, если через VPN идут только отдельные сайты.")
                }
            }
            SettingsGroup(title: "Сервисы") {
                SettingsRow(
                    symbol: "paperplane.fill", tint: Theme.telegram, title: "Прокси для Telegram",
                    text: s.telegramState == .unreachable ? "Telegram не отвечает" : s.telegram ? (s.telegramRunning ? "Работает" : "Не запущен") : "Выключен"
                ) {
                    Button("Настроить…") { telegramSheet = true }.buttonStyle(PillButtonStyle(tint: .gray))
                }
                SettingsRow(
                    symbol: "play.rectangle.fill", tint: Theme.youtube, title: "Видео YouTube — по TCP",
                    text: "Для 4K: адаптивная сама подбирает скорость видео по TCP, а у QUIC её не измерить"
                ) {
                    toggle(!s.videoQuic) { v in Task { await model.setVideoTCP(v) } }
                        .help("Позволяет измерять скорость видео в адаптивном режиме.")
                        .disabled(s.strategy != Strategy.adaptive.name)
                }
                SettingsRow(
                    symbol: "play.rectangle", tint: Theme.youtube, title: "Видео YouTube в стратегиях Windows",
                    text: "Регулирует окно TCP на видеосерверах YouTube. Действует только для стратегий Windows."
                ) {
                    toggle(s.videoWindow) { v in Task { await model.setVideoWindow(v) } }
                        .help("Попробуйте выключить, если видео на стратегии Windows часто останавливается.")
                        .disabled(!s.strategy.hasPrefix("nfqws "))
                }
                SettingsRow(
                    symbol: "gamecontroller.fill", tint: Theme.lagoon, title: "Игры",
                    text: "Как Game Filter в Windows-версии: порты 1024–65535 серверов игр", last: true
                ) {
                    Picker("Игры", selection: Binding(get: { s.game }, set: { v in Task { await model.setGame(v) } })) {
                        Text("Выкл").tag("off")
                        Text("TCP").tag("tcp")
                        Text("UDP").tag("udp")
                        Text("Оба").tag("all")
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            SettingsGroup(title: "О программе") {
                SettingsRow(symbol: "info.circle.fill", tint: Theme.glow, title: "zapret \(s.version)", text: versionText) {
                    HStack(spacing: 8) {
                        if model.updateAvailable {
                            Button("Обновить") { Task { await model.update() } }.buttonStyle(PillButtonStyle())
                        } else if model.checkingUpdates {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Проверить") { Task { await model.checkForUpdates() } }.buttonStyle(PillButtonStyle(tint: .gray))
                        }
                    }
                    .disabled(model.busy)
                }
                SettingsRow(
                    symbol: "sparkles", tint: .orange, title: "Что нового",
                    text: "Изменения версии \(s.version)"
                ) {
                    Button("Показать") { model.showWhatsNew() }.buttonStyle(PillButtonStyle(tint: .gray))
                }
                if !s.previous.isEmpty {
                    SettingsRow(
                        symbol: "clock.arrow.circlepath", tint: .gray, title: "Вернуть версию \(s.previous)",
                        text: "Если после обновления что-то стало хуже. Автообновление эту версию пропустит"
                    ) {
                        Button("Вернуть…") { confirmRollback = true }
                            .buttonStyle(PillButtonStyle(tint: .gray))
                            .disabled(model.busy)
                    }
                }
                SettingsRow(
                    symbol: "chevron.left.forwardslash.chevron.right", tint: .gray, title: "Исходный код",
                    text: "Свой движок и прокси для Telegram. Начало — zapret от bol-van и порт Flowseal", last: true
                ) {
                    Link("GitHub", destination: URL(string: "https://github.com/slow-ball/zapret-macos")!)
                        .font(.system(size: 13, weight: .medium))
                }
            }
            SettingsGroup(title: "Сброс и удаление") {
                SettingsRow(
                    symbol: "arrow.counterclockwise", tint: .orange, title: "Сбросить zapret",
                    text: "Стратегия, режимы и найденное — как после установки. Свои списки и эти настройки остаются"
                ) {
                    Button("Сбросить…") { confirmReset = true }
                        .buttonStyle(PillButtonStyle(tint: .gray))
                        .disabled(model.busy)
                }
                SettingsRow(
                    symbol: "trash.fill", tint: .red, title: "Удалить zapret",
                    text: "Остановит обход и уберёт службы, правила файрвола, движки, прокси и DNS для нейросетей", last: true
                ) {
                    Button("Удалить…") { confirmUninstall = true }
                        .buttonStyle(PillButtonStyle(tint: .red))
                        .disabled(model.busy)
                }
            }
        }
        .sheet(isPresented: $telegramSheet) { TelegramSheet() }
        .confirmationDialog("Вернуть версию \(model.status.previous)?", isPresented: $confirmRollback, titleVisibility: .visible) {
            Button("Вернуть \(model.status.previous)") { Task { await model.rollback() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("zapret поставит предыдущую версию и перезапустится. Понадобится пароль.")
        }
        .confirmationDialog("Сбросить zapret?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) { Task { await model.resetZapret() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Включится адаптивная стратегия для всех сайтов, история подбора и найденные сайты забудутся.")
        }
        .confirmationDialog("Удалить zapret?", isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Удалить zapret", role: .destructive) { Task { await model.uninstallZapret(everything: false) } }
            Button("Удалить zapret и приложение", role: .destructive) { Task { await model.uninstallZapret(everything: true) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Полное удаление сбросит настройки и отправит приложение, его данные и резервные копии в Корзину. Понадобится пароль.")
        }
    }

    private var packText: LocalizedStringKey {
        let s = model.status
        if !s.pack.isEmpty && s.packOn {
            let parts = s.pack.split(separator: "+")
            var stamp = s.pack
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd.HHmm"
            if parts.count == 2, let date = formatter.date(from: String(parts[1])) {
                stamp = String(parts[0]) + " · " + date.formatted(date: .abbreviated, time: .shortened)
            }
            return "Сейчас: \(stamp). Подписанный пакет, только стратегии и списки"
        }
        return "Новые стратегии Windows-версии без обновления zapret — подписанный пакет, только стратегии и списки"
    }

    private var versionText: LocalizedStringKey {
        if model.updateAvailable { return "Доступна версия \(model.remoteVersion ?? "")" }
        return model.remoteVersion == nil ? "Обновления не проверялись" : "Последняя версия"
    }

    private func toggle(_ value: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        SettingSwitch(value: value, set: set)
    }
}

/// A switch that flips as soon as it is clicked and waits for the script in the new position: a switch
/// that snaps back until the command answers looks broken. A command that failed (or a password dialog
/// that was cancelled) puts the switch back to what the script says
struct SettingSwitch: View {
    let value: Bool
    let set: (Bool) -> Void
    @State private var on: Bool

    init(value: Bool, set: @escaping (Bool) -> Void) {
        self.value = value
        self.set = set
        _on = State(initialValue: value)
    }

    var body: some View {
        Toggle(
            "",
            isOn: Binding(
                get: { on },
                set: { v in
                    guard v != on else { return }
                    on = v
                    set(v)
                })
        )
        .labelsHidden().toggleStyle(.switch).tint(Theme.glow)
        .onAppear { on = value }
        .onChange(of: value) { _, v in on = v }
        .task(id: on) {
            // nothing changed the switch in the script: put it back where the script has it
            guard on != value else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, on != value { on = value }
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).sectionTitle().padding(.leading, 4)
            VStack(spacing: 0) { content }
                .glassCard()
        }
    }
}

struct SettingsRow<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    var last = false
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                IconTile(symbol: symbol, gradient: LinearGradient(colors: [tint.opacity(0.8), tint], startPoint: .top, endPoint: .bottom), size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                accessory
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            if !last { Divider().padding(.leading, 58) }
        }
    }
}
