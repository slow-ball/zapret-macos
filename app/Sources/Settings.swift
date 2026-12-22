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

    @State private var search = ""
    var body: some View {
        let appearance = Self.matches(search, L("Оформление") + " " + L("Системная") + " " + L("Тёмная") + " " + L("Светлая") + " тема theme")
        let backup = Self.matches(
            search, L("Резервные копии") + " " + L("Экспортировать…") + " " + L("Импортировать…") + " JSON списки сайтов восстановить restore backup")
        let filtered = groups.compactMap { $0.filtered(search) }
        LazyVStack(alignment: .leading, spacing: 26) {
            HStack {
                PageHeader(title: "Настройки")
                Spacer()
                TextField("Поиск", text: $search)
                    .textFieldStyle(.roundedBorder).frame(width: 210)
                    .onExitCommand { search = "" }
            }
            if appearance {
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
            }
            if backup {
                ArchiveControls(hotkey: $hotkey)
            }
            ForEach(filtered) { group in group }
            if filtered.isEmpty && !appearance && !backup {
                ContentUnavailableView.search(text: search)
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
            Text("zapret удалит результаты подбора и сохранённые настройки сетей. Включится адаптивная стратегия для всех сайтов, а режим игр отключится.")
        }
        .confirmationDialog("Удалить zapret?", isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Удалить только службы zapret", role: .destructive) { Task { await model.uninstallZapret(everything: false) } }
            Button("Удалить приложение и все данные", role: .destructive) { Task { await model.uninstallZapret(everything: true) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Полное удаление сбросит настройки и отправит приложение, его данные и резервные копии в Корзину. Понадобится пароль.")
        }
    }

    nonisolated static func matches(_ query: String, _ text: String) -> Bool {
        let aliases = ["ютуб": "YouTube", "хром": "Chrome", "телеграм": "Telegram", "телеграмм": "Telegram", "впн": "VPN", "виндовс": "Windows"]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.localizedStandardContains(aliases[$0.lowercased()] ?? String($0))
        }
    }

    private var groups: [SettingsGroup] {
        let s = model.status
        return [
            SettingsGroup(title: "Запуск") {
                SettingsRow(
                    symbol: "power", tint: .green, title: "Включать zapret при запуске Mac",
                    text: "Служба запустится автоматически, даже если приложение закрыто."
                ) {
                    toggle(s.autostart) { v in Task { await model.setAutostart(v) } }
                }
                SettingsRow(
                    symbol: "macwindow", tint: Theme.glow, title: "Показывать zapret в строке меню при входе",
                    text: "Открывает приложение при входе в учётную запись. Запуск службы настраивается отдельно."
                ) {
                    toggle(model.loginItem) { model.setLoginItem($0) }
                }
                SettingsRow(
                    symbol: "command", tint: .gray, title: "Сочетание клавиш ⌃⌥Z",
                    text: "Нажмите Control + Option + Z в любом приложении, чтобы включить или выключить zapret."
                ) {
                    toggle(hotkey) { v in
                        HotKey.enabled = v; hotkey = v
                    }
                }
            },
            SettingsGroup(title: "Автоматизация") {
                SettingsRow(
                    symbol: "arrow.triangle.2.circlepath", tint: .orange, title: "Восстанавливать соединение",
                    text: "Каждые 5 минут проверяет доступность YouTube. В адаптивном режиме запоминает рабочие настройки для каждой сети."
                ) {
                    toggle(s.autofix) { v in Task { await model.setAutofix(v) } }
                        .help("Запоминает рабочие настройки каждой сети в авторежиме. Ручной выбор сохраняется.")
                }
                SettingsRow(
                    symbol: "arrow.down.circle", tint: Theme.lagoon, title: "Обновлять приложение автоматически",
                    text: "Скачивает обновление, пока окно zapret открыто. Устанавливает при следующем запуске."
                ) {
                    toggle(s.autoupdate) { v in Task { await model.setAutoupdate(v) } }
                }
                SettingsRow(
                    symbol: "square.stack.3d.down.forward.fill", tint: Theme.glow, title: "Обновлять стратегии Windows",
                    text: packText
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
            },
            SettingsGroup(title: "Уведомления") {
                SettingsRow(
                    symbol: "wifi.exclamationmark", tint: Theme.glow, title: "Сбои",
                    text: "Сообщать, если zapret остановился или YouTube перестал открываться."
                ) {
                    toggle(outages) { outages = $0 }
                }
                SettingsRow(symbol: "wifi", tint: Theme.glow, title: "Восстановление", text: "Сообщать, когда соединение восстановится.") {
                    toggle(recovery) { recovery = $0 }
                }
                SettingsRow(symbol: "arrow.down.circle", tint: Theme.glow, title: "Обновления", text: "Сообщать об установке новой версии zapret.") {
                    toggle(updates) { updates = $0 }
                }
            },
            SettingsGroup(title: "Экспериментальные настройки") {
                SettingsRow(
                    symbol: "waveform", tint: Theme.glow, title: "Отмечать паузы в Chrome",
                    text: "Паузы от 3 секунд в видео и музыке из Chrome попадают в раздел «Журнал» → YouTube. Только при питании от сети."
                ) {
                    toggle(chromeSignals) { chromeSignals = $0 }
                        .help(
                            "Запись появляется после продолжения воспроизведения. Это может быть и обычная пауза. При включённом VPN или энергосбережении проверка не работает."
                        )
                }

                SettingsRow(
                    symbol: "speedometer", tint: Theme.glow, title: "Проверять сайты парами",
                    text: "Ускоряет проверку стратегий. На медленном соединении замеры скорости могут быть менее точными."
                ) {
                    Toggle("", isOn: $pairedChecks).labelsHidden().toggleStyle(.switch)
                        .help("Проверяет два адреса одновременно. Для точных замеров на медленной сети лучше выключить.")
                }
            },
            SettingsGroup(title: "Сеть") {
                SettingsRow(
                    symbol: "network.badge.shield.half.filled", tint: Theme.warn, title: "Не отключать zapret при подключении VPN",
                    text: "Включите, если VPN используется только для части сайтов. Для остальных продолжит работать zapret."
                ) {
                    toggle(s.vpnKeep) { v in Task { await model.setVPNKeep(v) } }
                        .help("Оставляет zapret включённым при подключении VPN. Полезно, если через VPN идут только отдельные сайты.")
                }
            },
            SettingsGroup(title: "Сервисы") {
                SettingsRow(
                    symbol: "paperplane.fill", tint: Theme.telegram, title: "Прокси для Telegram",
                    text: s.telegramState == .unreachable ? "Telegram не отвечает" : s.telegram ? (s.telegramRunning ? "Работает" : "Не запущен") : "Выключен"
                ) {
                    Button("Настроить…") { telegramSheet = true }.buttonStyle(PillButtonStyle(tint: .gray))
                }
                if s.strategy == Strategy.adaptive.name {
                    SettingsRow(
                        symbol: "play.rectangle.fill", tint: Theme.youtube, title: "Загружать видео YouTube по TCP",
                        text: "В адаптивном режиме zapret сможет измерять скорость загрузки видео и подбирать настройки."
                    ) {
                        toggle(!s.videoQuic) { v in Task { await model.setVideoTCP(v) } }
                            .help("Позволяет измерять скорость видео в адаптивном режиме.")
                    }
                }
                if Strategy(name: s.strategy).isWindows {
                    SettingsRow(
                        symbol: "play.rectangle", tint: Theme.youtube, title: "Оптимизировать загрузку видео YouTube",
                        text: "Если видео часто останавливается, попробуйте выключить эту настройку и обновить страницу."
                    ) {
                        toggle(s.videoWindow) { v in Task { await model.setVideoWindow(v) } }
                            .help("Попробуйте выключить, если видео на стратегии Windows часто останавливается.")
                    }
                }
                SettingsRow(
                    symbol: "gamecontroller.fill", tint: Theme.lagoon, title: "Игры",
                    text: "Выберите протокол игры. Если он неизвестен, выберите «Оба»."
                ) {
                    Picker("Игры", selection: Binding(get: { s.game }, set: { v in Task { await model.setGame(v) } })) {
                        Text("Выкл").tag("off")
                        Text("TCP").tag("tcp")
                        Text("UDP").tag("udp")
                        Text("Оба").tag("all")
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            },
            SettingsGroup(title: "О программе") {
                SettingsRow(symbol: "info.circle.fill", tint: Theme.glow, title: "zapret \(model.appVersion)", text: versionText) {
                    HStack(spacing: 8) {
                        if model.versionsDiffer || model.updateAvailable {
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
                if !model.versionsDiffer && !s.previous.isEmpty {
                    SettingsRow(
                        symbol: "clock.arrow.circlepath", tint: .gray, title: "Вернуть версию \(s.previous)",
                        text: "После возврата zapret пропустит текущую версию при автоматическом обновлении."
                    ) {
                        Button("Вернуть…") { confirmRollback = true }
                            .buttonStyle(PillButtonStyle(tint: .gray))
                            .disabled(model.busy)
                    }
                }
                SettingsRow(
                    symbol: "chevron.left.forwardslash.chevron.right", tint: .gray, title: "Исходный код",
                    text: "Код приложения, движка и прокси Telegram на GitHub."
                ) {
                    Link("GitHub", destination: URL(string: "https://github.com/slow-ball/zapret-macos")!)
                        .font(.system(size: 13, weight: .medium))
                }
            },
            SettingsGroup(title: "Сброс и удаление") {
                SettingsRow(
                    symbol: "arrow.counterclockwise", tint: .orange, title: "Сбросить zapret",
                    text: "Включит адаптивную стратегию для всех сайтов и отключит режим игр. Ваши списки сайтов сохранятся."
                ) {
                    Button("Сбросить…") { confirmReset = true }
                        .buttonStyle(PillButtonStyle(tint: .gray))
                        .disabled(model.busy)
                }
                SettingsRow(
                    symbol: "trash.fill", tint: .red, title: "Удалить zapret",
                    text: "Удалит сетевые службы, правила и прокси zapret. Приложение можно оставить или удалить вместе с данными."
                ) {
                    Button("Удалить…") { confirmUninstall = true }
                        .buttonStyle(PillButtonStyle(tint: .red))
                        .disabled(model.busy)
                }
            },
        ]
    }
    private var packText: String.LocalizationValue {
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
            return "Стратегии и списки обновляются отдельно от приложения. Версия пакета — \(stamp)."
        }
        return "Раз в день проверяет, появились ли новые стратегии и списки сайтов, пока окно zapret открыто."
    }

    private var versionText: String.LocalizationValue {
        if model.versionsDiffer { return "Служба \(model.status.version) · Обновление не завершено" }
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

@resultBuilder
struct SettingsBuilder {
    static func buildExpression<Accessory>(_ row: SettingsRow<Accessory>) -> [SettingsEntry] {
        [SettingsEntry(id: L(row.title), description: L(row.text), view: AnyView(row))]
    }
    static func buildBlock(_ rows: [SettingsEntry]...) -> [SettingsEntry] { rows.flatMap { $0 } }
    static func buildOptional(_ rows: [SettingsEntry]?) -> [SettingsEntry] { rows ?? [] }
}
struct SettingsEntry: Identifiable {
    let id, description: String
    let view: AnyView
}
struct SettingsGroup: View, Identifiable {
    let id: String
    var entries: [SettingsEntry]

    init(title: String.LocalizationValue, @SettingsBuilder content: () -> [SettingsEntry]) {
        id = L(title)
        entries = content()
    }
    func filtered(_ query: String) -> Self? {
        var group = self
        group.entries = entries.filter { SettingsPage.matches(query, id + " " + $0.id + " " + $0.description) }
        return group.entries.isEmpty ? nil : group
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(id).sectionTitle().padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    entry.view
                    if entry.id != entries.last?.id { Divider().padding(.leading, 58) }
                }
            }.glassCard()
        }
    }
}

struct SettingsRow<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String.LocalizationValue
    let text: String.LocalizationValue
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                IconTile(symbol: symbol, gradient: LinearGradient(colors: [tint.opacity(0.8), tint], startPoint: .top, endPoint: .bottom), size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L(title)).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(L(text)).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                accessory.fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }
}
