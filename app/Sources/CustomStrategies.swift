import SwiftUI
import UniformTypeIdentifiers

/// The user's own strategies on the strategies page: one line of the engine's options, a file, a link
/// or a Windows .bat. The script checks every word and takes a dry run of the engine before it saves.
struct CustomCard: View {
    @Environment(AppModel.self) private var model
    @State private var editor = false
    @State private var importer = false
    @State private var linkSheet = false
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                IconTile(
                    symbol: "square.and.pencil",
                    gradient: LinearGradient(colors: [Theme.glow.opacity(0.8), Theme.glow], startPoint: .top, endPoint: .bottom), size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Свои стратегии").font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(
                        "Строка параметров движка: разбиение пакетов, фейки и то, как DPI их принимает. Можно взять файл, ссылку или .bat Windows-версии — движок проверит стратегию до сохранения."
                    )
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Свою…") { editor = true }
                    Button("Из файла…") { importer = true }
                    Button("Из ссылки…") { linkSheet = true }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                        Text("Добавить")
                    }.font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.busy)
            }
            if model.custom.isEmpty {
                Text("Пока своих нет — подойдут и стратегии, найденные глубоким подбором")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.custom) { c in
                        row(c)
                        if c != model.custom.last { Divider().padding(.leading, 10) }
                    }
                }
            }
        }
        .padding(16)
        .glassCard()
        .sheet(isPresented: $editor) { CustomEditorSheet().environment(model) }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task {
                if let e = await model.importCustom(url.path) { model.show(e) }
            }
        }
        .alert("Импорт из ссылки", isPresented: $linkSheet) {
            TextField("https://…", text: $link)
            Button("Импорт") {
                let url = link
                Task {
                    if let e = await model.importCustom(url) { model.show(e) }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Ссылка на файл со стратегией: свой формат, .bat Windows-версии или простой TOML.")
        }
    }

    private func row(_ c: CustomStrategy) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(c.name).font(.system(size: 13, weight: .semibold))
                Text(c.options).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(3).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button {
                Task { await model.removeCustom(c.name) }
            } label: {
                Image(systemName: "trash").foregroundStyle(Theme.bad)
            }
            .buttonStyle(.plain)
            .help("Убрать стратегию")
            .disabled(model.busy)
        }
        .padding(.vertical, 7)
    }
}

/// The editor: a name and one line of options, checked against the engine before it is saved
struct CustomEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var options = "--dpi-desync=multisplit --dpi-desync-split-pos=1"
    @State private var problem: String?
    @State private var good: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                IconTile(
                    symbol: "square.and.pencil",
                    gradient: LinearGradient(colors: [Theme.glow.opacity(0.8), Theme.glow], startPoint: .top, endPoint: .bottom), size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Своя стратегия").font(.system(size: 22, weight: .heavy, design: .rounded))
                    Text("Строка параметров движка. «Проверить» ничего не сохраняет: движок берёт стратегию в холостом запуске.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Имя", text: $name).textFieldStyle(.roundedBorder)
                TextEditor(text: $options)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 110)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                Text("Например: --dpi-desync=multisplit --dpi-desync-split-pos=1 --dpi-desync-autottl=2")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let good {
                Label(good, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ok)
            }
            HStack(spacing: 10) {
                if working { ProgressView().controlSize(.small) }
                Button("Проверить") {
                    working = true
                    problem = nil
                    good = nil
                    Task {
                        if let e = await model.checkCustom(options) {
                            problem = e
                        } else {
                            good = L("Движок принимает стратегию")
                        }
                        working = false
                    }
                }
                .buttonStyle(PillButtonStyle(tint: .gray))
                .disabled(working || options.isEmpty)
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    working = true
                    problem = nil
                    Task {
                        if let e = await model.addCustom(name: name, options: options) {
                            problem = e
                        } else {
                            dismiss()
                        }
                        working = false
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(working || name.isEmpty || options.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 620)
    }
}
