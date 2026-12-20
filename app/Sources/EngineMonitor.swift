import Foundation

extension Strategy {
    func matches(_ text: String) -> Bool {
        let terms = text.split(whereSeparator: \.isWhitespace)
        return terms.allSatisfy { title.localizedCaseInsensitiveContains(String($0)) }
    }
}

struct EngineMonitor {
    private var pid = 0
    private var sizes = [Int]()
    private var missed = 0
    private(set) var warning: String?
    mutating func sample(pid: Int, rss: Int, ready: Bool) {
        if self.pid != pid { self = Self(); self.pid = pid }
        missed = ready ? 0 : missed + 1
        if rss > 0 { sizes = Array((sizes + [rss]).suffix(6)) }
        if missed >= 3 {
            warning = L("Движок не готов к работе")
        } else if sizes.count == 6, let first = sizes.first, rss > first + 65536, zip(sizes, sizes.dropFirst()).allSatisfy({ $0 < $1 }) {
            warning = L("Память движка растёт")
        } else {
            warning = nil
        }
    }
}

extension AppModel {
    func inspectEngine() async {
        guard status.running, !offline, !status.vpn, !busy, !demo, Snapshot.folder == nil,
            check?.finished != false, deep?.finished != false
        else { engineMonitor = EngineMonitor(); return }
        guard Date().timeIntervalSince(lastEngineInspection) >= (economical ? 110 : 55) else { return }
        lastEngineInspection = Date()
        let marker = "/var/run/zapret-macos.guard"
        guard let raw = try? String(contentsOfFile: marker, encoding: .utf8), let pid = Int(raw.split(whereSeparator: \.isWhitespace).last ?? ""), pid > 1
        else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-p", String(pid), "-o", "state=,rss=,comm="]
        let result = await Shell.execute(p, timeout: 3)
        guard !busy, status.running, (try? String(contentsOfFile: marker, encoding: .utf8)) == raw else { return }
        let columns = result.out.split(whereSeparator: \.isWhitespace)
        let ready =
            columns.count == 3 && columns[2] == "/opt/zapret-macos/nfqws/bin/utunws" && !["T", "Z", "U"].contains(String(columns[0].prefix(1)))
            && FileManager.default.fileExists(atPath: "/var/run/zapret-macos.nfqws-ready")
        let old = engineMonitor.warning
        engineMonitor.sample(pid: pid, rss: columns.count == 3 ? Int(columns[1]) ?? 0 : 0, ready: ready)
        if let message = engineMonitor.warning, message != old { record(message) }
    }
}
