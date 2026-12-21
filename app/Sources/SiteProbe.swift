import Foundation
import SwiftUI

/// A single HTTPS request in the user's session. Never send paths, credentials,
/// cookies or fragments from pasted links. Do not follow redirects to other hosts.
struct SiteProbe: Equatable {
    let host: String
    let completed: Int
    let message: String
    let status: Int
    var ok: Bool { completed == 4 }

    static func domain(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 4096,
            let url = URL(string: value.contains("://") ? value : "https://" + value),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil, url.port == nil,
            let host = url.host?.lowercased(), host.utf8.count <= 253, host.contains("."),
            host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                (1...63).contains(part.count) && part.first != "-" && part.last != "-"
                    && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }), host.last?.isLetter == true
        else { return nil }
        return host
    }

    static func classify(_ host: String, _ output: Shell.Output) -> Self {
        let fields = output.out.split(separator: " ")
        let status = Int(fields.first ?? "") ?? 0
        let times = fields.dropFirst().map { Double($0) ?? 0 }
        func result(_ count: Int, _ message: String) -> Self { Self(host: host, completed: count, message: message, status: status) }
        switch output.status {
        case 6: return result(0, L("DNS не нашёл адрес сайта"))
        case 7: return result(1, L("Не удалось подключиться к серверу"))
        case 35, 51, 58, 60, 77, 83, 90, 91: return result(2, L("Не удалось установить защищённое соединение"))
        case 0 where (200..<300).contains(status): return result(4, L("Сайт ответил"))
        case 0 where (300..<400).contains(status): return result(4, L("Сайт ответил перенаправлением"))
        case 0 where status >= 400: return result(3, L("Сервер вернул ошибку"))
        default:
            guard times.count == 3 else { return result(-1, L("Проверка не удалась")) }
            if times[0] == 0 { return result(0, L("Не удалось получить адрес сайта")) }
            if times[1] == 0 { return result(1, L("Не удалось подключиться к серверу")) }
            if times[2] == 0 { return result(2, L("Не удалось установить защищённое соединение")) }
            return result(3, L("Загрузка страницы прервалась"))
        }
    }

    static func run(_ host: String) async -> Self {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        p.arguments = [
            "-q", "--silent", "--connect-timeout", "5", "--max-time", "10", "--output", "/dev/null",
            "--write-out", "%{http_code} %{time_namelookup} %{time_connect} %{time_appconnect}",
            "--url", "https://\(host)/",
        ]
        return classify(host, await Shell.execute(p, timeout: 12))
    }
}

struct SiteStages: View {
    let result: SiteProbe
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if result.completed >= 0 {
                HStack(spacing: 12) {
                    let names = ["DNS", L("Подключение"), "TLS", L("Страница")]
                    ForEach(names.indices, id: \.self) { i in
                        Label(
                            names[i],
                            systemImage: i < result.completed ? "checkmark.circle.fill" : i == result.completed ? "exclamationmark.circle.fill" : "circle"
                        )
                        .foregroundStyle(i < result.completed ? Theme.ok : i == result.completed ? Theme.warn : Color.secondary)
                    }
                }.font(.caption.weight(.medium))
            }
            Text(verbatim: result.host + " · " + result.message + (result.status > 0 ? " · HTTP \(result.status)" : ""))
                .font(.callout).textSelection(.enabled)
        }
    }
}
