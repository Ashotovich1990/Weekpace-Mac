import Foundation
import Darwin

public struct ScanResult: Sendable {
    public var ledger = Ledger()
    public var codexLimit: Reading?
    public var missing: Set<Provider> = []
    public var errors: Set<Provider> = []
    public init() {}
}

private struct FileState {
    var inode: UInt64
    var size: Int64 = 0
    var modified: Date = .distantPast
    var offset: Int64 = 0
    var endHash: Int?
    var usedUnterminatedLine = false
    var requests: [(String, Request)] = []
    var reading: Reading?
    var folder: String?
    var rollout: UUID?
    var hasRecords = false
    var previousTotal: Int?
    var previousTokens = Tokens()
}

private extension Tokens {
    init(_ value: JSON, provider: Provider) {
        func field(_ key: String) -> Int {
            guard let number = value[key] as? Int, (0...10_000_000_000).contains(number) else { return 0 }
            return number
        }
        let input = field("input_tokens")
        let output = field("output_tokens")
        if provider == .codex {
            // Codex already includes cache reads in input and reasoning in output.
            let reads = min(input, field("cached_input_tokens"))
            let writes = min(input - reads, field("cache_write_input_tokens"))
            self.init(input: input - reads - writes, writes: writes, reads: reads, output: output)
        } else {
            self.init(input: input, writes: field("cache_creation_input_tokens"),
                      reads: field("cache_read_input_tokens"), output: output)
        }
    }
    func increased(since other: Tokens) -> Tokens {
        Tokens(input: max(0, input - other.input), writes: max(0, writes - other.writes),
               reads: max(0, reads - other.reads), output: max(0, output - other.output))
    }
}

/// Use from one serial worker. Cache only counters and identities in RAM, never message text.
public final class LogStore {
    let codex: URL, claude: URL
    private let geminiRoot: URL?
    private var gemini: GeminiActivity?
    private let fm = FileManager.default
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private var index: [URL: FileState] = [:]
    private let iso = ISO8601DateFormatter()
    private let fractional = ISO8601DateFormatter()
    public init(codex: URL, claude: URL, gemini: URL? = nil) {
        self.codex = codex
        self.claude = claude
        self.geminiRoot = gemini
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    public func scan(now: Date, selected: Set<Provider> = Set(Provider.allCases)) -> ScanResult {
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var result = ScanResult()
        var active: Set<URL> = []
        var unique: [String: Request] = [:]
        var present = Set<Provider>()
        var anonymous: [String: [URL]] = [:]
        let roots: [(Provider, URL, Bool)] = [
            (.codex, codex.appendingPathComponent("sessions"), true),
            (.codex, codex.appendingPathComponent("archived_sessions"), false),
            (.claude, claude.appendingPathComponent("projects"), true)
        ]
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        for (provider, root, primary) in roots where selected.contains(provider) {
            var directory: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else { continue }
            present.insert(provider)
            var error = false
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants],
                    errorHandler: { _,_ in error = true; return true }) else {
                result.errors.insert(provider)
                continue
            }
            for case let file as URL in files where file.pathExtension == "jsonl" {
                do {
                    let metadata = try file.resourceValues(forKeys: keys)
                    guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
                          let modified = metadata.contentModificationDate, modified >= cutoff,
                          let bytes = metadata.fileSize else { continue }
                    active.insert(file)
                    let size = Int64(bytes)
                    if index[file]?.modified != modified || index[file]?.size != size {
                        let inode = try fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? UInt64 ?? 0
                        var state = index.removeValue(forKey: file) ?? FileState(inode: inode)
                        if inode != state.inode || size <= state.size { state = FileState(inode: inode) }
                        try read(file, provider, &state, cutoff: cutoff)
                        state.modified = modified
                        state.size = size
                        index[file] = state
                    }
                    guard let source = index[file] else { continue }
                    // Old transcripts can lack a session ID. Ignore an archived copy only when
                    // both its filename and bytes match an active anonymous legacy transcript.
                    if provider == .codex, source.rollout == nil, !source.hasRecords {
                        if primary {
                            anonymous[file.lastPathComponent, default: []].append(file)
                        } else if anonymous[file.lastPathComponent]?.contains(where: {
                            index[$0]?.size == size && fm.contentsEqual(atPath: $0.path, andPath: file.path)
                        }) == true { continue }
                    }
                    if let reading = source.reading, let week = reading.weekly,
                       week.reset > now, reading.observed <= now, reading.observed > (result.codexLimit?.observed ?? .distantPast) {
                        result.codexLimit = reading
                    }
                    for (key, request) in source.requests where request.date >= cutoff && request.date <= now {
                        if let previous = unique[key] {
                            if previous.tokens.total > request.tokens.total ||
                                (previous.tokens.total == request.tokens.total && previous.date <= request.date) { continue }
                        }
                        unique[key] = request
                    }
                } catch { result.errors.insert(provider) }
            }
            if error { result.errors.insert(provider) }
        }
        index = index.filter { active.contains($0.key) }
        result.missing = Set(roots.map { $0.0 }).intersection(selected).subtracting(present)
        var requests = Array(unique.values)
        if let geminiRoot, selected.contains(.gemini) {
            let reader = gemini ?? GeminiActivity(root: geminiRoot)
            gemini = reader
            let recent = reader.scan(cutoff: cutoff, now: now)
            if recent.missing { result.missing.insert(.gemini) }
            if recent.incomplete { result.errors.insert(.gemini) }
            requests += recent.requests
        } else { gemini = nil }
        result.ledger = Ledger(requests)
        return result
    }

    private func read(_ url: URL, _ provider: Provider, _ state: inout FileState, cutoff: Date) throws {
        guard let file = fopen(url.path, "r") else { throw CocoaError(.fileReadUnknown) }
        var raw: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(raw); fclose(file) }
        // A compacted transcript can reuse the inode and grow beyond the old EOF.
        // Verify continuity with a short in-memory fingerprint, without retaining text.
        func endHash(at offset: Int64) -> Int? {
            guard offset > 0 else { return nil }
            let length = Int(min(512, offset))
            var bytes = [UInt8](repeating: 0, count: length)
            guard pread(fileno(file), &bytes, length, offset - Int64(length)) == length else { return nil }
            return bytes.hashValue
        }
        // Revisit an incomplete JSON fragment from its start. A valid last record that
        // already contributed counters needs a fresh scan if its writer changes it.
        if state.usedUnterminatedLine || (state.offset > 0 && (state.endHash == nil || endHash(at: state.offset) != state.endHash)) {
            state = FileState(inode: state.inode)
        }
        if state.offset > 0, fseeko(file, state.offset, SEEK_SET) != 0 { throw CocoaError(.fileReadUnknown) }
        while true {
            let count = getline(&raw, &capacity, file)
            guard count > 0, let line = raw else { break }
            let offset = state.offset
            // A writer can be between two halves of a line. Revisit its start on the next append.
            if line[count - 1] == 10 { state.offset += Int64(count) }
            switch provider {
            case .gemini: return // Antigravity stores counters in SQLite, never in JSONL.
            case .codex:
                if strstr(line, "\"token_count\"") == nil && strstr(line, "\"token_usage_record\"") == nil
                    && strstr(line, "\"session_meta\"") == nil && strstr(line, "\"turn_context\"") == nil { continue }
            case .claude:
                if strstr(line, "\"usage\"") == nil || strstr(line, "\"assistant\"") == nil { continue }
            }
            autoreleasepool {
                let data = Data(bytesNoCopy: line, count: count, deallocator: .none)
                guard let json = try? JSONSerialization.jsonObject(with: data) as? JSON else { return }
                if line[count - 1] != 10 { state.usedUnterminatedLine = true }
                // A long-running session can start before the token history cutoff.
                if provider == .codex, let type = json["type"] as? String,
                   type == "session_meta" || type == "turn_context" {
                    let metadata = json["payload"] as? JSON
                    if type == "session_meta" {
                        state.rollout = (metadata?["id"] as? String).flatMap(UUID.init(uuidString:))
                    }
                    if type == "session_meta" || metadata?["cwd"] != nil {
                        state.folder = FolderUsage.name(for: metadata?["cwd"] as? String, home: home)
                    }
                    return
                }
                guard let stamp = json["timestamp"] as? String,
                      let date = fractional.date(from: stamp) ?? iso.date(from: stamp) else { return }
                let fallback = "\(state.inode)-\(offset)"
                if provider == .claude {
                    guard date >= cutoff, json["type"] as? String == "assistant",
                          let body = json["message"] as? JSON,
                          let usage = body["usage"] as? JSON else { return }
                    let model = body["model"] as? String ?? "Unknown"
                    guard model != "<synthetic>" else { return }
                    let key = body["id"] as? String ?? json["requestId"] as? String ?? json["uuid"] as? String ?? fallback
                    let tokens = Tokens(usage, provider: .claude)
                    if tokens.total > 0 {
                        let folder = FolderUsage.name(for: json["cwd"] as? String, home: home)
                        state.requests.append(("a-" + key, Request(.claude, date, model, tokens, folder: folder)))
                    }
                } else {
                    parseCodex(json, date, fallback, &state, inWindow: date >= cutoff)
                }
            }
        }
        if ferror(file) != 0 { throw CocoaError(.fileReadUnknown) }
        state.endHash = endHash(at: state.offset)
    }

    private func parseCodex(_ json: JSON, _ date: Date, _ fallback: String, _ state: inout FileState,
                            inWindow: Bool) {
        guard let payload = json["payload"] as? JSON else { return }
        let model = payload["model"] as? String ?? "Unknown"
        switch json["type"] as? String {
        case "token_usage_record":
            guard let usage = payload["usage"] as? JSON else { return }
            state.hasRecords = true
            guard inWindow else { return }
            let key = payload["response_id"] as? String ?? fallback
            let tokens = Tokens(usage, provider: .codex)
            if tokens.total > 0 {
                state.requests.append(("c-" + key, Request(.codex, date, model, tokens, folder: state.folder)))
            }
        case "event_msg":
            guard payload["type"] as? String == "token_count" else { return }
            if inWindow, let rate = payload["rate_limits"] as? JSON,
               let reading = Codex.reading(rate, observed: date, origin: .codexLog), reading.weekly != nil,
               date >= (state.reading?.observed ?? .distantPast) {
                state.reading = reading
            }
            // Modern sessions mirror each record in token_count. Older clients only emitted token_count.
            guard !state.hasRecords, let info = payload["info"] as? JSON else { return }
            let cumulative = info["total_token_usage"] as? JSON
            let total = cumulative?["total_tokens"] as? Int
            if let total, total == state.previousTotal { return }
            let previous = state.previousTokens
            if let cumulative {
                state.previousTotal = total
                state.previousTokens = Tokens(cumulative, provider: .codex)
            }
            // The first snapshot inside the window can include weeks of earlier activity.
            // Read older counters as a baseline, even when starting the app for the first time.
            guard inWindow else { return }
            let last = (info["last_token_usage"] as? JSON).map { Tokens($0, provider: .codex) }
            let tokens = last ?? state.previousTokens.increased(since: previous)
            if tokens.total > 0 {
                // An archived prefix can share the UUID and counters of a longer resumed file.
                let key: String
                if let rollout = state.rollout, let total {
                    key = "\(rollout.uuidString)-\(date.timeIntervalSinceReferenceDate)-\(total)"
                } else {
                    key = fallback
                }
                state.requests.append(("legacy-" + key, Request(.codex, date, model, tokens, folder: state.folder)))
            }
        default: break
        }
    }
}
