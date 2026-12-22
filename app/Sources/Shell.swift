import Foundation

/// Runs zapret.sh: the root-owned copy in /opt/zapret-macos. Commands that change the system go
/// through `sudo -n`, allowed without a password by the rule zapret.sh installs (see install_sudoers).
enum Shell {
    /// ZAPRET_SCRIPT points at another copy, for development
    static let script = ProcessInfo.processInfo.environment["ZAPRET_SCRIPT"] ?? "/opt/zapret-macos/zapret.sh"

    struct Output {
        let status: Int32
        let out: String
        let err: String
        var ok: Bool { status == 0 }
        var timedOut: Bool { status == -2 }
        /// sudo has no rule for us yet: the root copy is older than the app
        var needsPassword: Bool { err.contains("password is required") || err.contains("a terminal is required") }
    }

    static var installed: Bool { FileManager.default.isExecutableFile(atPath: script) }

    /// A long command the user may stop: the search of strategies, the deep search, the search for sites.
    /// SIGTERM goes to sudo, which hands it to the script; its trap puts back the strategy that ran before
    final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false

        var cancelled: Bool { lock.withLock { stopped } }

        func attach(_ p: Process) {
            lock.withLock {
                process = p
                if stopped { p.terminate() }
            }
        }

        /// a command that has already finished is not cancelled: its result stands
        func cancel() {
            lock.withLock {
                guard let process else {
                    stopped = true
                    return
                }
                if process.isRunning {
                    stopped = true
                    process.terminate()
                }
            }
        }
    }

    static func run(_ args: [String], root: Bool = false) async -> Output {
        await execute(process(args, root: root), timeout: commandTimeout(args.first))
    }

    static func commandTimeout(_ command: String?) -> TimeInterval {
        let timeout: TimeInterval
        switch command {
        case "status": timeout = 6
        case "stop": timeout = 30
        // The script may wait for a background search, reload, then do a cold start.
        case "start": timeout = 65
        case "update": timeout = 900
        case "install", "uninstall", "pack", "site", "learn", "check", "diag": timeout = 600
        case "list", "found", "ladder": timeout = 15
        default: timeout = 120
        }
        return timeout
    }

    // A child of the script may keep stdout or stderr open after the command exits.
    // Anonymous files let us wait for the command itself, without waiting for pipe EOF.
    private static func scratch() throws -> FileHandle {
        var path = Array((NSTemporaryDirectory() + "/zapret-command.XXXXXX").utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        unlink(path)
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func execute(_ p: Process, timeout: TimeInterval?, input: String? = nil) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let out = try scratch(), err = try scratch()
                    defer { try? out.close(); try? err.close() }
                    p.standardOutput = out
                    p.standardError = err
                    if let input {
                        let source = try scratch()
                        try source.write(contentsOf: Data(input.utf8))
                        try source.seek(toOffset: 0)
                        p.standardInput = source
                    } else {
                        p.standardInput = FileHandle.nullDevice
                    }
                    let done = DispatchSemaphore(value: 0)
                    p.terminationHandler = { _ in done.signal() }
                    try p.run()
                    if done.wait(timeout: timeout.map { .now() + $0 } ?? .distantFuture) == .timedOut {
                        if p.isRunning { p.terminate() }
                        if done.wait(timeout: .now() + 1) == .timedOut, p.isRunning {
                            kill(p.processIdentifier, SIGKILL)
                        }
                        continuation.resume(returning: Output(status: -2, out: "", err: L("Команда не ответила вовремя")))
                        return
                    }
                    func read(_ file: FileHandle) throws -> String {
                        try file.seek(toOffset: 0)
                        return String(decoding: try file.readToEnd() ?? Data(), as: UTF8.self)
                    }
                    let result = try Output(status: p.terminationStatus, out: read(out), err: read(err))
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(returning: Output(status: -1, out: "", err: error.localizedDescription))
                }
            }
        }
    }

    /// Runs as root and hands every output line over as it comes (check --json)
    static func stream(_ args: [String], job: Job? = nil, line: @escaping @MainActor @Sendable (String) -> Void) async -> Output {
        await Task.detached(priority: .userInitiated) {
            let p = process(args, root: true)
            let input = Pipe()
            if args.contains("--playback") {
                p.standardInput = input
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            }
            // Drain errors independently so a full stderr pipe cannot block stdout.
            guard let err = try? scratch() else { return Output(status: -1, out: "", err: L("Не получилось")) }
            defer { try? err.close() }
            let out = Pipe()
            p.standardOutput = out
            p.standardError = err
            do { try p.run() } catch {
                return Output(status: -1, out: "", err: error.localizedDescription)
            }
            job?.attach(p)
            var buffer = Data()
            let handle = out.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let message = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                    if args.contains("--playback"), message.hasPrefix("{\"event\":\"playback\"") {
                        let result = await VideoProbe.sample(cancelled: { job?.cancelled == true })
                        if job?.cancelled != true { try? input.fileHandleForWriting.write(contentsOf: Data((result + "\n").utf8)) }
                    } else {
                        await line(message)
                    }
                    buffer.removeSubrange(buffer.startIndex...nl)
                }
            }
            p.waitUntilExit()
            try? err.seek(toOffset: 0)
            let e = try? err.readToEnd()
            return Output(status: p.terminationStatus, out: "", err: String(decoding: e ?? Data(), as: UTF8.self))
        }.value
    }

    /// Runs a script as root with the macOS password dialog: updates, and the first start
    /// after an upgrade, before the passwordless rule exists
    static func admin(_ script: String, _ args: [String]) async -> Output {
        // snapshots run unattended: no password dialogs
        if Snapshot.folder != nil { return Output(status: 1, out: "", err: "нужен пароль администратора") }
        let command = "cd / && " + ([script] + args).map(quote).joined(separator: " ")
        let source = "do shell script \(appleString(command)) with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"]
        return await execute(p, timeout: max(120, commandTimeout(args.first)), input: source)
    }

    private static func process(_ args: [String], root: Bool) -> Process {
        let p = Process()
        p.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        // a development copy (ZAPRET_SCRIPT) runs as is, without sudo
        if root, ProcessInfo.processInfo.environment["ZAPRET_SCRIPT"] == nil {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            p.arguments = ["-n", script] + args
        } else {
            p.executableURL = URL(fileURLWithPath: script)
            p.arguments = args
        }
        return p
    }

    private static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
