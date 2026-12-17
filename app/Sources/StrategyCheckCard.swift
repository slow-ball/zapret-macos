import SwiftUI

struct CheckCard: View {
    let run: CheckRun
    /// while it runs: stops it, the strategy from before comes back
    var cancel: (() -> Void)?
    @State private var cancelling = false
    @State private var report = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if run.finished {
                        if run.cancelled {
                            Label("Подбор отменён — работает прежняя стратегия", systemImage: "xmark.circle")
                                .foregroundStyle(.secondary)
                        } else if let target = run.target, let result = run.results.first, run.error == nil {
                            Label(Strategy(name: target).title, systemImage: "speedometer")
                            Text(result.pass == "0/0" ? L("Не удалось запустить стратегию") : L("Доступно адресов") + " · " + result.pass).font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let best = run.best {
                            if run.partial {
                                Label("Включена \(Strategy(name: best).title) — открывает не всё", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Theme.warn)
                            } else {
                                Label("Включена \(Strategy(name: best).title)", systemImage: "checkmark.seal.fill")
                                    .foregroundStyle(Theme.ok)
                            }
                        } else {
                            Label(run.error ?? L("Не получилось"), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.bad)
                        }
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Проверено \(run.results.count) из \(run.total)")
                    }
                    Spacer()
                    if run.finished {
                        Button("Отчёт") { report = true }
                            .buttonStyle(PillButtonStyle(tint: .gray, size: .small))
                            .help("Что проверено и как — для себя и для Issue")
                    }
                    if !run.finished, let cancel {
                        Button(cancelling ? "Отменяю…" : "Отменить") {
                            cancelling = true
                            cancel()
                        }
                        .buttonStyle(PillButtonStyle(tint: .gray, size: .small))
                        .disabled(cancelling)
                    }
                }
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                if !run.finished { ProgressView(value: run.progress).tint(Theme.glow).animation(Theme.spring, value: run.progress) }
                if !run.excluded.isEmpty { Text("VPN · " + run.excluded).font(.caption).foregroundStyle(.secondary) }
                if let r = run.results.first(where: { $0.name == (run.target ?? run.best) }) {
                    ProbeDetails(result: r, excluded: run.excluded)
                }
                let working = run.results.filter(\.ok).sorted {
                    ($0.name == run.best ? 1 : 0, $0.media == "played" ? 1 : 0, $0.voice ? 1 : 0, $0.kbps) > (
                        $1.name == run.best ? 1 : 0, $1.media == "played" ? 1 : 0, $1.voice ? 1 : 0, $1.kbps
                    )
                }
                if run.target == nil, !working.isEmpty {
                    let top = working.prefix(5)
                    let max = Double(Swift.max(1, top.map(\.kbps).max() ?? 1))
                    ForEach(top) { r in
                        HStack(spacing: 8) {
                            Text(Strategy(name: r.name).title).font(.system(size: 12)).frame(width: 190, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(Theme.aurora).frame(width: max > 0 ? g.size.width * Double(r.kbps) / max : 0)
                            }
                            .frame(height: 6)
                            Text(speedText(r.kbps)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(
                                width: 74, alignment: .trailing)
                            if r.voiceTested {
                                Image(systemName: r.voice ? "waveform" : "waveform.slash").foregroundStyle(r.voice ? Theme.ok : Color.secondary)
                                    .help(r.voice ? "Голос в Discord работает" : "Голос в Discord не работает")
                                // a provider may cut one TLS version only: the same page with 1.2 forced
                            }
                            if r.tlsTested {
                                Text("TLS 1.2").font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundStyle(r.tls12 ? Theme.ok : Color.secondary)
                                    .opacity(r.tls12 ? 1 : 0.45)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                // a part of the sites opens with these: the search found nothing that opens all of them
                let partial = run.results.filter(\.partial).sorted { $0.kbps > $1.kbps }
                if run.partial, run.target == nil, !partial.isEmpty {
                    Divider()
                    Text("Открывают часть сайтов").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(partial.prefix(5)) { r in
                        HStack(spacing: 8) {
                            Text(Strategy(name: r.name).title).font(.system(size: 12)).foregroundStyle(.secondary)
                                .frame(width: 190, alignment: .leading)
                            Text(r.voice ? "голос ✓" : "голос ✗").font(.system(size: 11)).foregroundStyle(.secondary)
                            Spacer()
                            if r.kbps > 0 { Text(speedText(r.kbps)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .animation(Theme.spring, value: run.results.count)
        }
        // a new search: the button is fresh again
        .onChange(of: run.finished) { _, finished in if !finished { cancelling = false } }
        .sheet(isPresented: $report) { CheckReportSheet() }
    }
}
