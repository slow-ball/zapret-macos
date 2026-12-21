import SwiftUI

func sentenceCapitalized(_ text: String) -> String {
    if text.hasPrefix("https://") || text.hasPrefix("http://") { return text }
    guard let first = text.first, first.isLowercase else { return text }
    return first.uppercased() + String(text.dropFirst())
}

struct DiagnosticsPage: View {
    @Environment(AppModel.self) private var model
    @State private var reportSheet = false
    @State private var videoExpanded = false
    @State private var mediaURL = ""
    @State private var mediaResult: String?
    @State private var probingVideo = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            PageHeader(title: "Проверка", subtitle: "Проверьте приложение, сеть и браузеры. Рядом с найденными проблемами появятся подсказки.")
            summary
            if let advice = model.connectionAdvice {
                Card {
                    HStack {
                        Label(advice, systemImage: "lightbulb").font(.callout)
                        Spacer()
                        Button("Проверить") { Task { if await model.refreshStatus() { await model.recheckServices() } } }.disabled(
                            model.busy || model.videoTask != nil)
                    }
                }
            }
            NextFix()
            IntegrityCard()
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(Theme.spring) { videoExpanded.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.right").font(.caption.bold()).rotationEffect(.degrees(videoExpanded ? 90 : 0))
                        Text("Проверить загрузку видео YouTube")
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if videoExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Вставьте адрес запроса videoplayback из вкладки «Сеть» браузера. Адрес используется только для этой проверки.").font(.caption)
                        TextField("https://…googlevideo.com/videoplayback", text: $mediaURL)
                        Button("Проверить видео") {
                            let url = mediaURL
                            probingVideo = true
                            Task {
                                mediaResult = await Health.videoSample(url)
                                probingVideo = false
                            }
                        }.disabled(probingVideo || mediaURL.isEmpty)
                        if let mediaResult { Text(mediaResult).font(.caption) }
                    }.padding(.top, 8)
                }
            }
            if let e = model.diagError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
            }
            ForEach(model.diagnostics.filter { !$0.items.isEmpty }) { section in
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.title).sectionTitle()
                    Card(padding: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(section.items) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    icon(item.kind)
                                    Text(sentenceCapitalized(item.text)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    if let fix = item.fix {
                                        Button(AppModel.fixTitle(fix)) { Task { await model.applyFix(fix) } }
                                            .controlSize(.small)
                                            .buttonStyle(.borderedProminent)
                                            .tint(item.kind == .info ? Color.gray : Theme.glow)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { if model.diagnostics.isEmpty { await model.runDiagnostics() } }
        .sheet(isPresented: $reportSheet) { ReportSheet() }
    }

    private var summary: some View {
        let problems = model.diagnostics.flatMap(\.items).filter { $0.kind == .bad || $0.kind == .warn }.count
        let ok = problems == 0 && !model.diagnostics.isEmpty
        let idle = model.diagRunning || model.diagnostics.isEmpty
        return HStack(spacing: 18) {
            Image(systemName: idle ? "stethoscope" : ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 30, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .symbolEffect(.pulse, isActive: model.diagRunning)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.diagRunning ? "Проверяю…" : model.diagnostics.isEmpty ? "Проверка" : ok ? "Всё в порядке" : "Есть что исправить: \(problems)")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                Text(idle ? "Около 15 секунд" : ok ? "zapret, сеть и сервисы в порядке" : "Кнопки «Исправить» — рядом с проблемами")
                    .font(.system(size: 12)).opacity(0.85)
            }
            .foregroundStyle(.white)
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Button(model.diagnostics.isEmpty ? "Проверить" : "Проверить снова") { Task { await model.runDiagnostics() } }
                    .buttonStyle(PillButtonStyle(tint: .white.opacity(0.95), text: ok ? Theme.ok : Theme.glow))
                    .disabled(model.diagRunning)
                Button("Сохранить отчёт") { Task { await model.saveReport() } }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).disabled(model.diagRunning)
                Button("Сообщить о проблеме") { reportSheet = true }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(20)
        .background(
            ok
                ? AnyShapeStyle(
                    LinearGradient(
                        colors: [Theme.ok.opacity(0.9), Color(red: 0.1, green: 0.65, blue: 0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                : AnyShapeStyle(Theme.aurora),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .animation(Theme.spring, value: ok)
    }

    @ViewBuilder private func icon(_ kind: DiagItem.Kind) -> some View {
        switch kind {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
        case .bad: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.bad)
        case .warn: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
        case .info: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}

/// The report before it goes anywhere: the user sees and may edit every line
struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var report = ""
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                IconTile(
                    symbol: "ladybug.fill", gradient: LinearGradient(colors: [Color.orange.opacity(0.85), .orange], startPoint: .top, endPoint: .bottom),
                    size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Сообщить о проблеме").font(.system(size: 22, weight: .heavy, design: .rounded))
                    Text("Откроется форма на GitHub с этим отчётом — останется указать провайдера и что не работает.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Label(
                "Адреса IP, имя пользователя и компьютера, пути заменены. Свои списки сайтов и проверенные сайты в отчёт не попадают. Текст можно поправить.",
                systemImage: "lock.shield.fill"
            )
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ok).fixedSize(horizontal: false, vertical: true)
            ZStack {
                TextEditor(text: $report)
                    .font(.system(size: 11, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .glassCard()
                if loading { ProgressView("Собираю отчёт…").controlSize(.small) }
            }
            .frame(height: 300)
            HStack {
                Button("Скопировать") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    model.show(L("Отчёт скопирован"))
                }
                .buttonStyle(PillButtonStyle(tint: .gray)).disabled(loading)
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Открыть на GitHub") {
                    model.openIssue(report)
                    dismiss()
                }
                .buttonStyle(PillButtonStyle())
                .disabled(loading)
            }
        }
        .padding(26)
        .frame(width: 620)
        .task {
            report = await model.buildReport()
            loading = false
        }
    }
}
