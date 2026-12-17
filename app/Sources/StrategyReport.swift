import SwiftUI

/// The report of the last search: what was tried, what opened, the line without zapret — and the runs
/// before it. The script keeps it under check/, so the app only shows it
struct CheckReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                IconTile(
                    symbol: "doc.text.magnifyingglass",
                    gradient: LinearGradient(colors: [Theme.glow.opacity(0.8), Theme.glow], startPoint: .top, endPoint: .bottom), size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Отчёт проверки").font(.system(size: 22, weight: .heavy, design: .rounded))
                    Text("Пригодится, чтобы понять, что мешает, и в Issue на GitHub.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            ZStack {
                TextEditor(text: $text)
                    .font(.system(size: 11, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .glassCard()
                if loading { ProgressView().controlSize(.small) }
            }
            .frame(height: 320)
            HStack {
                Button("Скопировать") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    model.show(L("Отчёт скопирован"))
                }
                .buttonStyle(PillButtonStyle(tint: .gray)).disabled(loading)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 640)
        .task {
            await model.loadCheckReport()
            text = model.checkReport ?? L("Отчётов пока нет")
            loading = false
        }
    }
}
