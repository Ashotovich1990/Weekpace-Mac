import Foundation
import Darwin

public enum LimitIssue: String, Error, Codable, Sendable {
    case unavailable, noTrustedFolder, signedOut, unexpected, timeout
}

/// The CLIs manage authentication. The dashboard never reads a login token or sends a model prompt.
public struct Providers: Sendable {
    let home: URL
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    /// Locate supported tools without launching them, reading sessions or checking sign-in.
    public var installed: Set<Provider> {
        let search = CLIPaths(home: home)
        return Set(Provider.allCases.filter { search.executable(for: $0) != nil })
    }
    public func refresh(_ provider: Provider) throws -> Reading {
        let search = CLIPaths(home: home)
        guard let binary = search.executable(for: provider) else { throw LimitIssue.unavailable }
        guard let directory = (provider == .claude ? trustedFolder() : home) else { throw LimitIssue.noTrustedFolder }
        return try execute(provider, binary: binary, directory: directory, timeout: 16, search: search)
    }

    /// Read only the directory trust flags. Never answer or dismiss an approval prompt.
    func trustedFolder() -> URL? {
        struct Project: Decodable { let hasTrustDialogAccepted: Bool? }
        struct Config: Decodable { let projects: [String: Project] }
        let config = home.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: config),
              let sites = try? JSONDecoder().decode(Config.self, from: data).projects else { return nil }
        let parent = home.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        // Rank existing trust entries before touching the filesystem. Prefer a
        // project that is less likely to prompt for macOS file access.
        let protected = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"]
            .map { home.appendingPathComponent($0).path.lowercased() }
        func needsAccess(_ name: String) -> Bool {
            let path = name.lowercased()
            return protected.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        let choices = sites.filter { $0.value.hasTrustDialogAccepted == true }.keys.sorted {
            let left = needsAccess($0), right = needsAccess($1)
            if left != right { return !left }
            return $0.count == $1.count ? $0 < $1 : $0.count < $1.count
        }
        for name in choices {
            guard name.hasPrefix(home.path + "/") else { continue }
            let url = URL(fileURLWithPath: name, isDirectory: true)
            guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(parent),
                  (try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map({
                      $0.isDirectory == true && $0.isSymbolicLink != true
                  }) == true else { continue }
            return url
        }
        return nil
    }

    func execute(_ provider: Provider, binary: URL, directory: URL, timeout: Double,
                 search: CLIPaths? = nil) throws -> Reading {
        let task = Process()
        task.executableURL = binary
        task.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment.filter {
            ["USER","LOGNAME","TMPDIR","SHELL","__CF_USER_TEXT_ENCODING"].contains($0.key)
        }
        env["HOME"] = home.path
        env["PATH"] = (search ?? CLIPaths(home: home)).path(for: binary)
        env["LANG"] = "en_US.UTF-8"
        env["TERM"] = "xterm-256color"
        env["NO_COLOR"] = "1"
        env["DISABLE_AUTOUPDATER"] = "1"
        env["CLAUDE_CODE_SKIP_PROMPT_HISTORY"] = "1"
        env["CLAUDE_CODE_DISABLE_TERMINAL_TITLE"] = "1"
        env["CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY"] = "1"
        task.environment = env

        let reader: FileHandle, writer: FileHandle
        var slave: FileHandle?
        if provider == .claude {
            var masterFD: Int32 = -1, slaveFD: Int32 = -1
            var size = winsize(ws_row: UInt16(TerminalScreen.rows), ws_col: UInt16(TerminalScreen.columns),
                               ws_xpixel: 0, ws_ypixel: 0)
            guard openpty(&masterFD, &slaveFD, nil, nil, &size) == 0 else { throw LimitIssue.unavailable }
            _ = fcntl(masterFD, F_SETFD, FD_CLOEXEC)
            let tty = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
            slave = tty
            reader = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
            writer = reader
            task.standardInput = tty
            task.standardOutput = tty
            task.standardError = tty
            task.arguments = ["--safe-mode", "--setting-sources", "user", "--strict-mcp-config", "--no-chrome", "--tools", ""]
        } else {
            let input = Pipe(), output = Pipe()
            task.standardInput = provider == .gemini ? FileHandle.nullDevice : input
            task.standardOutput = output
            task.standardError = FileHandle.nullDevice
            reader = output.fileHandleForReading
            writer = input.fileHandleForWriting
            task.arguments = provider == .gemini ? ["usage", "--json"] : ["app-server", "--stdio"]
        }
        do { try task.run() } catch { throw LimitIssue.unavailable }
        try? slave?.close()
        defer {
            try? writer.close()
            if reader !== writer { try? reader.close() }
            // Clean up only this child. A stuck CLI must never hold up another provider.
            for n in 0...25 where task.isRunning {
                if n == 4 { Darwin.kill(task.processIdentifier, SIGTERM) }
                if n == 24 { Darwin.kill(task.processIdentifier, SIGKILL) }
                usleep(20000)
            }
        }
        if provider == .codex {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
            let requests = #"""
            {"id":0,"method":"initialize","params":{"clientInfo":{"name":"weekpace","title":"Weekpace","version":"\#(version)"}}}
            {"method":"initialized","params":{}}
            {"id":1,"method":"account/rateLimits/read","params":null}
            """#
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            try writer.write(contentsOf: Data((requests + "\n").utf8))
        }

        var buffer = Data()
        var temp = [UInt8](repeating: 0, count: 32768)
        var poller = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        enum Phase { case startup, command, reading }
        var phase = Phase.startup
        let start = ProcessInfo.processInfo.systemUptime
        var completeSince: Double?
        var best: Reading?
        while ProcessInfo.processInfo.systemUptime - start < timeout {
            let ready = poll(&poller, 1, 100)
            if ready < 0 && errno == EINTR { continue }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            if ready > 0 {
                let n = Darwin.read(reader.fileDescriptor, &temp, temp.count)
                if n <= 0 { break }
                buffer.append(contentsOf: temp.prefix(n))
                guard buffer.count < 512 * 1024 else { throw LimitIssue.unexpected }
            } else if !task.isRunning || ready < 0 { break }
            // The one-shot Google command writes one JSON document, possibly in chunks.
            if provider == .gemini { continue }
            if provider == .codex {
                while let newline = buffer.firstIndex(of: 10) {
                    let packet = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    guard let object = try? JSONSerialization.jsonObject(with: packet) as? JSON,
                          object["id"] as? Int == 1 else { continue }
                    if let read = Codex.parse(packet, now: Date()) { return read }
                    if let error = object["error"] as? JSON, Codex.requiresSignIn(error) {
                        throw LimitIssue.signedOut
                    }
                    throw LimitIssue.unexpected
                }
                continue
            }

            if ready == 0 && phase != .startup {
                if let since = completeSince, elapsed - since > 0.75, let best { return best }
                continue
            }
            let screen = TerminalScreen.render(buffer)
            let lower = screen.lowercased()
            if lower.contains("do you trust") || lower.contains("quick safety check") || lower.contains("trust this folder") {
                throw LimitIssue.noTrustedFolder
            }
            if lower.contains("please run /login") || lower.contains("select login method") || lower.contains("not logged in") {
                throw LimitIssue.signedOut
            }
            switch phase {
            case .startup:
                guard elapsed >= 0.75, lower.contains("claude code"), lower.contains("safe mode"),
                      screen.contains("❯") else { continue }
                try writer.write(contentsOf: Data("/usage".utf8))
                phase = .command
            case .command:
                // Only submit the selected, recognized built-in command. No free text is sent.
                guard Claude.canSubmitUsage(screen) else { continue }
                try writer.write(contentsOf: Data([13]))
                phase = .reading
            case .reading:
                if lower.contains("couldn't load usage") || lower.contains("failed to load usage") {
                    throw LimitIssue.unexpected
                }
                if let reading = Claude.parse(screen, now: Date()) {
                    if reading.weekly != best?.weekly || reading.extras != best?.extras { completeSince = elapsed }
                    best = reading
                    if let since = completeSince, elapsed - since > 0.75 { return reading }
                } else { best = nil; completeSince = nil }
            }
        }
        if ProcessInfo.processInfo.systemUptime - start >= timeout { throw LimitIssue.timeout }
        if provider == .gemini {
            let reading = try Gemini.parse(buffer, now: Date())
            while task.isRunning && ProcessInfo.processInfo.systemUptime - start < timeout { usleep(10000) }
            guard !task.isRunning else { throw LimitIssue.timeout }
            guard task.terminationStatus == 0 else { throw LimitIssue.unexpected }
            return reading
        }
        throw LimitIssue.unexpected
    }
}
