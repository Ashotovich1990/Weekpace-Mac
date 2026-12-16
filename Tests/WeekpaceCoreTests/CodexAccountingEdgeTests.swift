import Foundation
import Testing
@testable import WeekpaceCore

/// Codex and Claude roots in a unique temporary directory. Every change gets a distinct recent
/// modification time so the scanner never misses an edit, even when the size is unchanged.
private final class CodexRoots {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-accounting-" + UUID().uuidString)
    let manager = FileManager.default
    let codexHome: URL, claudeHome: URL, store: LogStore
    private var tick = 0

    init(sessions: Bool = true) throws {
        let c = root.appendingPathComponent("codex"), a = root.appendingPathComponent("claude")
        codexHome = c
        claudeHome = a
        store = LogStore(codex: c, claude: a)
        try manager.createDirectory(at: a.appendingPathComponent("projects"), withIntermediateDirectories: true)
        if sessions {
            try manager.createDirectory(at: c.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        }
    }
    deinit { try? manager.removeItem(at: root) }

    func session(_ name: String) -> URL { codexHome.appendingPathComponent("sessions/2026/12/12/\(name).jsonl") }
    func archived(_ name: String) -> URL { codexHome.appendingPathComponent("archived_sessions/\(name).jsonl") }

    /// Creates a new file. `terminated: false` leaves the last line without its newline.
    func write(_ url: URL, _ lines: [String], terminated: Bool = true) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let text = lines.joined(separator: "\n") + (terminated && !lines.isEmpty ? "\n" : "")
        try Data(text.utf8).write(to: url)
        try touch(url)
    }
    /// Appends in place, keeping the inode.
    func append(_ url: URL, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try touch(url)
    }
    /// Truncates to zero bytes in place, keeping the inode.
    func truncate(_ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try touch(url)
    }
    func touch(_ url: URL) throws {
        tick += 1
        try manager.setAttributes([.modificationDate: now.addingTimeInterval(Double(tick - 1000))], ofItemAtPath: url.path)
    }
    func scan(_ store: LogStore? = nil) -> ScanResult { (store ?? self.store).scan(now: now) }
    func cold() -> LogStore { LogStore(codex: codexHome, claude: claudeHome) }
}

/// Codex rollout lines in the shapes evidenced by LogTests.swift.
private enum CodexLine {
    /// Modern per-response record. Defaults give Tokens(input: 10, writes: 7, reads: 83, output: 22), total 122.
    static func record(_ id: String, at stamp: String, input: Int = 100, cached: Int = 83,
                       writes: Int = 7, output: Int = 22) -> String {
        #"{"timestamp":"\#(stamp)","type":"token_usage_record","payload":{"response_id":"\#(id)","model":"gpt-a","usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"cache_write_input_tokens":\#(writes),"output_tokens":\#(output),"total_tokens":\#(input + output)}}}"#
    }
    /// `token_count` event. `total` is the session's cumulative counter. Without `last`, only
    /// the cumulative counter is present, as written by older clients.
    static func tokenCount(at stamp: String, total: (input: Int, output: Int),
                           last: (input: Int, output: Int)? = nil) -> String {
        let counters = #""total_token_usage":{"input_tokens":\#(total.input),"output_tokens":\#(total.output),"total_tokens":\#(total.input + total.output)}"#
        let recent = last.map { #","last_token_usage":{"input_tokens":\#($0.input),"output_tokens":\#($0.output),"total_tokens":\#($0.input + $0.output)}"# } ?? ""
        return #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{\#(counters)\#(recent)}}}"#
    }
    static func meta(_ cwd: String) -> String {
        #"{"timestamp":"2026-12-01T00:00:00Z","type":"session_meta","payload":{"cwd":"\#(cwd)"}}"#
    }
}

@Suite struct CodexAccountingEdgeTests {

    /// Date boundaries, end to end through real parsing of millisecond timestamps.
    /// Provider week = [2026-12-07T01:00:00Z, now], from `end` minus seven days. Earlier periods
    /// step back seven days and each boundary instant belongs to the newer period. The ledger keeps
    /// [now - 30 days, now]. Output counts are powers of two, so each sum identifies its members.
    @Test func parsedBoundariesLandInTheSameWeekForReportActivityAndFolders() throws {
        let logs = try CodexRoots()
        let cases: [(String, Int)] = [
            ("2026-12-07T01:00:00.000Z", 1),    // week start itself: this week
            ("2026-12-07T00:59:59.999Z", 2),    // 1 ms before the start: previous period
            ("2026-12-12T21:00:00.000Z", 4),    // exactly now: this week
            ("2026-12-12T21:00:00.001Z", 8),    // 1 ms in the future: not counted yet
            ("2026-11-30T01:00:00.000Z", 16),   // previous period's own start: previous period
            ("2026-11-30T00:59:59.999Z", 32),   // two periods back
            ("2026-11-12T20:59:59.999Z", 64),   // 1 ms before the 30-day cutoff: dropped
            ("2026-11-12T21:00:00.000Z", 128)   // exactly the cutoff: in the ledger, before the 4th period
        ]
        let lines: [String] = [CodexLine.meta("/scratch/app")] + cases.enumerated().map { index, item in
            CodexLine.record("r\(index)", at: item.0, input: 0, cached: 0, writes: 0, output: item.1)
        }
        try logs.write(logs.session("bounds"), lines)
        let ledger = logs.scan().ledger
        #expect(ledger.requests.map(\.tokens.output).sorted() == [1, 2, 4, 16, 32, 128])

        let report = Report(.codex, now: now, ledger: ledger, log: Reading(.codexLog, now, Meter("Weekly", 10, end)))
        #expect(report.start == instant("2026-12-07T01:00:00Z"))
        #expect(report.tokens == Tokens(output: 1 + 4))
        #expect(report.activity.map(\.tokens.output) == [1 + 4, 2 + 16, 32, 0])
        let folders = FolderUsage.current(ledger, provider: .codex, from: report.start, now: now)
        #expect(folders.map(\.name) == ["app"])
        #expect(folders.map(\.tokens).reduce(Tokens(), +) == report.tokens)
    }

    /// Retained requests on truncation. Truncating in place keeps the inode and shrinks the
    /// file, so the old response must disappear and every per-file counter must restart. A leaked
    /// `hasRecords` would ignore the new legacy snapshot. A leaked cumulative baseline (122)
    /// would clamp its 50-token advance to zero.
    @Test func inPlaceTruncationForgetsOldResponsesAndPerFileCounters() throws {
        let logs = try CodexRoots()
        let file = logs.session("truncated")
        try logs.write(file, [
            CodexLine.record("old", at: "2026-12-12T19:00:00.000Z"),
            CodexLine.tokenCount(at: "2026-12-12T19:00:00.010Z", total: (100, 22), last: (100, 22))
        ])
        #expect(logs.scan().ledger.requests.map(\.tokens.total) == [122])

        try logs.truncate(file)
        let empty = logs.scan()
        #expect(empty.ledger.requests.isEmpty)
        #expect(empty.errors.isEmpty)

        try logs.append(file, CodexLine.tokenCount(at: "2026-12-12T20:00:00.000Z", total: (40, 10)) + "\n")
        for store in [logs.store, logs.cold()] {
            #expect(logs.scan(store).ledger.requests.map(\.tokens) == [Tokens(input: 40, output: 10)])
        }
    }

    /// Empty, blank and malformed lines and files add nothing and are not read errors:
    /// truncated JSON, non-JSON text containing a marker, a JSON array, an unparseable timestamp,
    /// and string or negative counters. Only the single well-formed record counts.
    @Test func emptyBlankAndMalformedCodexInputIsIgnoredWithoutAnError() throws {
        let logs = try CodexRoots()
        try logs.write(logs.session("empty"), [])
        try logs.write(logs.session("blank"), ["", "", ""])
        try logs.write(logs.session("broken"), [
            #"{"timestamp":"2026-12-12T19:00:00Z","type":"token_usage_record","payload":{"response_id":"cut""#,
            #"not json "token_count""#,
            #"["token_usage_record"]"#,
            CodexLine.record("badStamp", at: "yesterday"),
            #"{"timestamp":"2026-12-12T19:01:00Z","type":"token_usage_record","payload":{"response_id":"junk","usage":{"input_tokens":"100","output_tokens":-5}}}"#,
            CodexLine.record("ok", at: "2026-12-12T19:02:00.000Z")
        ])
        let result = logs.scan()
        #expect(result.errors.isEmpty)
        #expect(result.missing.isEmpty)
        #expect(result.ledger.requests.map(\.tokens) == [Tokens(input: 10, writes: 7, reads: 83, output: 22)])
    }

    /// Session forks and copies, modern records. The same `response_id` in two rollouts counts
    /// once. With equal usage the earliest timestamp wins, so the request keeps the parent's time
    /// and folder. The fork's own response still counts. The parent's mirror token_count is ignored
    /// because the file has records.
    @Test func aResponseRecordCopiedIntoAForkCountsOnceAtItsOriginalTime() throws {
        let logs = try CodexRoots()
        try logs.write(logs.session("parent"), [
            CodexLine.meta("/scratch/alpha"),
            CodexLine.record("shared", at: "2026-12-12T19:00:00.000Z"),
            CodexLine.tokenCount(at: "2026-12-12T19:00:00.010Z", total: (100, 22), last: (100, 22))
        ])
        try logs.write(logs.session("fork"), [
            CodexLine.meta("/scratch/beta"),
            CodexLine.record("shared", at: "2026-12-12T19:30:00.000Z"),
            CodexLine.record("forkOnly", at: "2026-12-12T19:31:00.000Z", input: 0, cached: 0, writes: 0, output: 5)
        ])
        let requests = logs.scan().ledger.requests.sorted { $0.date < $1.date }
        #expect(requests.map(\.tokens.total) == [122, 5])
        #expect(requests.map(\.date) == [instant("2026-12-12T19:00:00Z"), instant("2026-12-12T19:31:00Z")])
        #expect(requests.map(\.folder) == ["alpha", "beta"])
    }

    /// A copied archive has a different inode. Count each advance only once and
    /// retain the independent session whose first snapshot has the same offset.
    @Test func aCopiedLegacyRolloutCountsOnceButADistinctSessionAtTheSameOffsetStillCounts() throws {
        let logs = try CodexRoots()
        let original = logs.session("legacy")
        try logs.write(original, [
            CodexLine.tokenCount(at: "2026-12-12T18:00:00.000Z", total: (100, 22), last: (100, 22)),
            CodexLine.tokenCount(at: "2026-12-12T18:05:00.000Z", total: (200, 44), last: (100, 22))
        ])
        let copy = logs.archived("legacy")
        try logs.manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try logs.manager.copyItem(at: original, to: copy)
        try logs.touch(copy)
        try logs.write(logs.session("other"), [
            CodexLine.tokenCount(at: "2026-12-12T18:10:00.000Z", total: (40, 10), last: (40, 10))
        ])
        let ledger = logs.scan().ledger
        #expect(ledger.requests.count == 3)
        #expect(ledger.requests.map(\.tokens.total).reduce(0, +) == 294)
    }

    @Test func independentLegacyRolloutsWithIdenticalCountersMustBothCount() throws {
        let logs = try CodexRoots()
        let same = CodexLine.tokenCount(at: "2026-12-12T18:00:00.000Z", total: (40, 10), last: (40, 10))
        try logs.write(logs.session("first"), [same])
        try logs.write(logs.session("second"), [same])
        #expect(logs.scan().ledger.requests.count == 2)
    }

    @Test func archivedPrefixAndLongerSessionShareTheRecordedSessionID() throws {
        let logs = try CodexRoots()
        let session = UUID().uuidString
        let meta = #"{"timestamp":"2026-12-12T17:00:00.000Z","type":"session_meta","payload":{"id":"\#(session)"}}"#
        let first = CodexLine.tokenCount(at: "2026-12-12T18:00:00.000Z", total: (40, 10), last: (40, 10))
        let second = CodexLine.tokenCount(at: "2026-12-12T18:01:00.000Z", total: (80, 20), last: (40, 10))
        try logs.write(logs.archived("old"), [meta, first])
        try logs.write(logs.session("resumed"), [meta, first, second])
        #expect(logs.scan().ledger.requests.count == 2)
        try logs.write(logs.session("other"), [meta.replacingOccurrences(of: session, with: UUID().uuidString), first])
        #expect(logs.scan().ledger.requests.count == 3)
    }

    /// Archive-only activity should remain visible in the dashboard.
    @Test func archivedOnlyCodexLogsAreCountedAndNotReportedMissing() throws {
        let logs = try CodexRoots(sessions: false)
        try logs.write(logs.archived("done"), [CodexLine.record("archived", at: "2026-12-12T19:00:00.000Z")])
        let result = logs.scan()
        #expect(result.ledger.requests.map(\.tokens.total) == [122])
        #expect(!result.missing.contains(.codex))
    }

    @Test func interruptedTailIsParsedWhenCompletedAndRecheckedIfInvalidated() throws {
        let logs = try CodexRoots()
        let file = logs.session("writing")
        let first = CodexLine.record("first", at: "2026-12-12T18:00:00.000Z")
        let second = CodexLine.record("second", at: "2026-12-12T18:00:01.000Z")
        try logs.write(file, [first, String(second.dropLast(3))], terminated: false)
        #expect(logs.scan().ledger.requests.count == 1)
        for (i, ch) in second.suffix(3).enumerated() {
            try logs.append(file, String(ch))
            #expect(logs.scan().ledger.requests.count == (i == 2 ? 2 : 1))
        }
        try logs.append(file, "extra characters\n")
        #expect(logs.scan().ledger.requests.count == 1)
        try logs.append(file, second + "\n")
        #expect(logs.scan().ledger.requests.count == 2)
    }

    /// A complete final line still waiting for its newline counts once, and never again after the
    /// newline and later lines arrive. This covers records and cumulative-only legacy snapshots.
    /// Committed lines come first, so a resume-from-offset implementation re-reads only the tail.
    /// Three legacy deltas contribute 1000, 122 and 128 tokens.
    @Test func anUnterminatedFinalLineCountsOnceAfterItIsCompleted() throws {
        let logs = try CodexRoots()
        let modern = logs.session("modern"), legacy = logs.session("legacy")
        try logs.write(modern, [CodexLine.record("a", at: "2026-12-12T19:00:00.000Z"),
                                CodexLine.record("b", at: "2026-12-12T19:05:00.000Z")], terminated: false)
        try logs.write(legacy, [CodexLine.tokenCount(at: "2026-12-12T19:00:00.000Z", total: (900, 100)),
                                CodexLine.tokenCount(at: "2026-12-12T19:05:00.000Z", total: (1000, 122))], terminated: false)
        #expect(logs.scan().ledger.requests.map(\.tokens.total).sorted() == [122, 122, 122, 1000])

        try logs.append(modern, "\n" + CodexLine.record("c", at: "2026-12-12T19:10:00.000Z") + "\n")
        try logs.append(legacy, "\n" + CodexLine.tokenCount(at: "2026-12-12T19:10:00.000Z", total: (1100, 150)) + "\n")
        for store in [logs.store, logs.cold()] {
            #expect(logs.scan(store).ledger.requests.map(\.tokens.total).sorted() == [122, 122, 122, 122, 128, 1000])
        }
    }
}
