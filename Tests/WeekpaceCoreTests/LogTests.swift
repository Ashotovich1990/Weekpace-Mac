import Testing
import Foundation
@testable import WeekpaceCore

private final class Logs {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let codex: URL, claude: URL, store: LogStore
    let manager = FileManager.default
    init() throws {
        let c = root.appendingPathComponent("codex"), a = root.appendingPathComponent("claude")
        codex = c.appendingPathComponent("sessions/2026/12/rollout.jsonl")
        claude = a.appendingPathComponent("projects/project/a.jsonl")
        store = LogStore(codex: c, claude: a)
        try manager.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    deinit { try? manager.removeItem(at: root) }
    func write(_ url: URL, _ lines: String...) throws {
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try manager.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
    func append(_ url: URL, _ bytes: String) throws {
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data(bytes.utf8))
        try manager.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
}
private let record = #"{"timestamp":"2026-12-12T19:45:00.112Z","type":"token_usage_record","payload":{"response_id":"response","model":"gpt-a","usage":{"input_tokens":100,"cached_input_tokens":83,"cache_write_input_tokens":7,"output_tokens":22,"reasoning_output_tokens":10,"total_tokens":122}}}"#
private let event = #"{"timestamp":"2026-12-12T19:45:00.124Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"output_tokens":22,"total_tokens":122},"last_token_usage":{"input_tokens":100,"cached_input_tokens":80,"output_tokens":22,"reasoning_output_tokens":10,"total_tokens":122}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":52,"window_minutes":10080,"resets_at":1797627600}}}}"#
private let claudeLine = #"{"timestamp":"2026-12-12T19:45:00Z","message":{"id":"msg_1","model":"claude-a","usage":{"input_tokens":4,"cache_creation_input_tokens":12,"cache_read_input_tokens":1200,"output_tokens":40,"output_tokens_details":{"thinking_tokens":22}}},"requestId":"r1","type":"assistant"}"#

@Test func sessionFoldersFollowUsageAcrossTurnsAndAppends() throws {
    let logs = try Logs()
    let old = #"{"timestamp":"2024-01-01T00:00:00Z","type":"session_meta","payload":{"cwd":"/scratch/alpha"}}"#
    let turn = #"{"timestamp":"2026-12-12T19:46:00Z","type":"turn_context","payload":{"cwd":"/scratch/beta/"}}"#
    try logs.write(logs.codex, old, record, event)
    let message = claudeLine.replacingOccurrences(of: #""message":"#, with: #""cwd":"/other/beta","message":"#)
    try logs.write(logs.claude, message, message)
    let first = logs.store.scan(now: now).ledger
    #expect(first.requests.count == 2)
    #expect(first.requests.first(where: { $0.provider == .codex })?.folder == "alpha")
    #expect(first.requests.first(where: { $0.provider == .claude })?.folder == "beta")
    let second = record.replacingOccurrences(of: #""response""#, with: #""second""#)
    try logs.append(logs.codex, turn + "\n" + second + "\n")
    let active = logs.store.scan(now: now).ledger
    let requests = active.requests.filter { $0.provider == .codex }
    #expect(requests.compactMap(\.folder).sorted() == ["alpha", "beta"])
    #expect(requests.map(\.tokens.total).reduce(0, +) == 244)
}

@Test func legacyUsageAndUnattributedMessagesNeverBorrowAnUnrelatedFolder() throws {
    let logs = try Logs()
    let turn = #"{"timestamp":"2026-12-12T19:40:00Z","type":"turn_context","payload":{"cwd":"/scratch/summaries"}}"#
    let nonsession = #"{"timestamp":"2026-12-12T19:42:00Z","type":"event_msg","payload":{"cwd":"/other/fake","type":"user_message"}}"#
    try logs.write(logs.codex, turn, nonsession, event)
    try logs.write(logs.claude, claudeLine)
    let requests = logs.store.scan(now: now).ledger.requests
    #expect(requests.first(where: { $0.provider == .codex })?.folder == "summaries")
    #expect(requests.first(where: { $0.provider == .claude })?.folder == nil)
    try logs.write(logs.codex, record)
    #expect(logs.store.scan(now: now).ledger.requests.allSatisfy { $0.folder == nil })
}

@Test func codexDoesNotDoubleCountShadowEventsOrCachedAndReasoningTokens() throws {
    let logs = try Logs()
    try logs.write(logs.codex, record, event, event, record)
    let result = logs.store.scan(now: now)
    #expect(result.ledger.requests.count == 1)
    #expect(result.ledger.requests.first?.tokens == Tokens(input: 10, writes: 7, reads: 83, output: 22))
    #expect(result.ledger.requests.first?.model == "gpt-a")
    #expect(result.codexLimit?.weekly?.used == 52)
    #expect(result.codexLimit?.origin == .codexLog)
}
@Test func legacySnapshotsContributeOncePerAdvanceAndStopWhenRecordsStart() throws {
    let logs = try Logs()
    let previous = event.replacingOccurrences(of: "19:45:00", with: "19:43:00")
    try logs.write(logs.codex, previous, previous, record, event)
    let data = logs.store.scan(now: now)
    #expect(data.ledger.requests.count == 2)
    #expect(data.ledger.totals(.codex, from: .distantPast, until: now).total == 244)
}

@Test func reversedMirrorsKeepTheModernBreakdownAndTheLatestQuota() throws {
    for lines in [[event, record], [event, event, record, event], [record, event], [event, record, record]] {
        let logs = try Logs()
        try logs.write(logs.codex, lines.joined(separator: "\n"))
        let scan = logs.store.scan(now: now)
        #expect(scan.ledger.requests.map(\.tokens) == [Tokens(input: 10, writes: 7, reads: 83, output: 22)])
        #expect(scan.ledger.requests.first?.model == "gpt-a")
        #expect(scan.codexLimit?.weekly?.used == 52)
    }
}

@Test func appendedModernRecordReplacesOnlyItsOwnMirrorEvenWithAnArchivedPrefix() throws {
    let logs = try Logs()
    let session = #"{"type":"session_meta","payload":{"id":"\#(UUID().uuidString)"}}"#
    let archive = logs.store.codex.appendingPathComponent("archived_sessions/copied.jsonl")
    let first = cumulative("2026-12-12T19:43:00Z", input: 9, output: 2)
    try logs.write(logs.codex, session, first, event)
    try logs.write(archive, session, first, event)
    #expect(logs.store.scan(now: now).ledger.requests.count == 2)
    try logs.append(logs.codex, record + "\n")
    let cold = LogStore(codex: logs.store.codex, claude: logs.store.claude)
    for reader in [logs.store, cold] {
        let scan = reader.scan(now: now)
        #expect(scan.ledger.requests.map(\.tokens.total).sorted() == [11, 122])
        #expect(scan.ledger.requests.contains { $0.model == "gpt-a" })
    }
    try logs.manager.removeItem(at: logs.codex)
    #expect(logs.store.scan(now: now).ledger.requests.map(\.tokens.total).sorted() == [11, 122])
}

@Test func distinctCountersAndIndependentResponsesSurviveTheSwitchToModernRecords() throws {
    let logs = try Logs()
    let different = cumulative("2026-12-12T19:45:00Z", input: 99, output: 23)
    let second = record.replacingOccurrences(of: #""response""#, with: #""other""#)
    try logs.write(logs.codex, different, record, second)
    #expect(logs.store.scan(now: now).ledger.requests.count == 3)
}
@Test func claudeGroupsStreamedBlocksAndNestedSubagentsByMessageIdentity() throws {
    let logs = try Logs()
    let earlier = claudeLine.replacingOccurrences(of: #""output_tokens":40"#, with: #""output_tokens":3"#)
    let subagent = logs.claude.deletingLastPathComponent().appendingPathComponent("folder/subagents/agent-x.jsonl")
    let other = claudeLine.replacingOccurrences(of: "msg_1", with: "msg_2")
    try logs.write(logs.claude, earlier, claudeLine, "{invalid", claudeLine.replacingOccurrences(of: "assistant", with: "user"))
    try logs.write(subagent, other, earlier, claudeLine.replacingOccurrences(of: "claude-a", with: "<synthetic>"))
    let data = logs.store.scan(now: now)
    #expect(data.ledger.requests.count == 2)
    #expect(data.ledger.totals(.claude, from: .distantPast, until: now) == Tokens(input: 8, writes: 24, reads: 2400, output: 80))
}
@Test func incrementalScanSurvivesPartialWritesTruncationAndRemoval() throws {
    let logs = try Logs()
    try logs.write(logs.claude, claudeLine)
    let other = claudeLine.replacingOccurrences(of: "msg_1", with: "msg_3")
    try logs.append(logs.claude, String(other.prefix(30)))
    #expect(logs.store.scan(now: now).ledger.requests.count == 1)
    try logs.append(logs.claude, String(other.dropFirst(30)))
    #expect(logs.store.scan(now: now).ledger.requests.count == 2)
    try logs.append(logs.claude, "\n")
    #expect(logs.store.scan(now: now).ledger.requests.count == 2)
    try logs.write(logs.claude, other)
    #expect(logs.store.scan(now: now).ledger.requests.count == 1)
    try logs.manager.removeItem(at: logs.claude)
    #expect(logs.store.scan(now: now).ledger.requests.isEmpty)
}
@Test func missingRootsAndUntrustedPathsDoNotTurnIntoActivity() throws {
    let logs = try Logs()
    try logs.write(logs.codex, record.replacingOccurrences(of: "2026-12", with: "2027-01"))
    let linked = logs.codex.deletingLastPathComponent().appendingPathComponent("link.jsonl")
    let elsewhere = logs.root.appendingPathComponent("elsewhere.jsonl")
    try logs.write(elsewhere, record)
    try logs.manager.createSymbolicLink(at: linked, withDestinationURL: elsewhere)
    try logs.manager.removeItem(at: logs.root.appendingPathComponent("claude"))
    let result = logs.store.scan(now: now)
    #expect(result.ledger.requests.isEmpty)
    #expect(result.missing == [.claude])
}
@Test func codexSelectsTheWeekByDurationInTheMainBucket() throws {
    let data = Data(#"{"id":1,"result":{"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":9,"windowDurationMins":300,"resetsAt":1797116400},"secondary":{"usedPercent":31,"windowDurationMins":10080,"resetsAt":1797627600}}},"rateLimits":{"limitId":"other","primary":{"usedPercent":81,"windowDurationMins":10080,"resetsAt":1797627600}}}}"#.utf8)
    let reading = try #require(Codex.parse(data, now: now))
    #expect(reading.weekly?.used == 31)
    #expect(reading.extras.first?.used == 9)
    #expect(reading.origin == .codexCLI)
}
@Test func codexCanHaveOnlyAWeeklyPrimaryOrNoLimit() {
    let single = #"{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":0,"windowDurationMins":10080,"resetsAt":1797627600}}}}"#
    #expect(Codex.parse(Data(single.utf8), now: now)?.weekly?.used == 0)
    #expect(Codex.parse(Data(single.replacingOccurrences(of: "1797627600", with: "123").utf8), now: now)?.weekly == nil)
    #expect(Codex.parse(Data(#"{"id":1,"error":{"code":404}}"#.utf8), now: now) == nil)
}

@Test func anInPlaceRewriteLargerThanTheOldLogDropsStaleRequests() throws {
    let logs = try Logs()
    try logs.write(logs.claude, claudeLine)
    #expect(logs.store.scan(now: now).ledger.requests.count == 1)
    let replacement = claudeLine.replacingOccurrences(of: "msg_1", with: "replacement")
        .replacingOccurrences(of: "claude-a", with: "claude-b")
    let file = try FileHandle(forWritingTo: logs.claude)
    try file.truncate(atOffset: 0)
    try file.write(contentsOf: Data((replacement + "\n").utf8))
    try file.close()
    let scan = logs.store.scan(now: now)
    #expect(scan.ledger.requests.map(\.model) == ["claude-b"])
}

@Test func liveSubagentsAndStreamedParentMatchAColdScan() throws {
    let logs = try Logs()
    let agents = logs.claude.deletingLastPathComponent().appendingPathComponent("session/subagents")
    let partial = claudeLine.replacingOccurrences(of: #""output_tokens":40"#, with: #""output_tokens":3"#)
    try logs.write(logs.claude, partial)
    try logs.write(agents.appendingPathComponent("a.jsonl"), claudeLine.replacingOccurrences(of: "msg_1", with: "msg_a"))
    #expect(logs.store.scan(now: now).ledger.requests.count == 2)
    try logs.write(agents.appendingPathComponent("b.jsonl"), claudeLine.replacingOccurrences(of: "msg_1", with: "msg_b"))
    try logs.append(logs.claude, claudeLine + "\n")
    let cold = LogStore(codex: logs.store.codex, claude: logs.store.claude)
    for store in [logs.store, cold] {
        let data = store.scan(now: now).ledger
        #expect(data.requests.count == 3)
        #expect(data.totals(.claude, from: .distantPast, until: now) == Tokens(input: 12, writes: 36, reads: 3600, output: 120))
    }
}

@Test func movingALegacyCodexRolloutToTheArchivePreservesTotals() throws {
    let logs = try Logs()
    let next = event.replacingOccurrences(of: #""total_tokens":122},"last_token_usage""#,
                                          with: #""total_tokens":244},"last_token_usage""#)
    try logs.write(logs.codex, event, next)
    let before = logs.store.scan(now: now).ledger
    let archive = logs.store.codex.appendingPathComponent("archived_sessions")
    try logs.manager.createDirectory(at: archive, withIntermediateDirectories: true)
    try logs.manager.moveItem(at: logs.codex, to: archive.appendingPathComponent("rollout.jsonl"))
    let after = logs.store.scan(now: now).ledger
    for data in [before, after] {
        #expect(data.requests.count == 2)
        #expect(data.totals(.codex, from: .distantPast, until: now).total == 244)
    }
}

/// 32 days before `now`. A store that was running then saw these lines inside its window.
private let monthAgo = instant("2026-11-10T13:00:00Z")

/// Legacy snapshot with only `total_token_usage`, the branch `parseCodex` handles with
/// `last ?? state.previousTokens.increased(since: previous)`.
private func cumulative(_ stamp: String, input: Int, output: Int) -> String {
    #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"output_tokens":\#(output),"total_tokens":\#(input + output)}}}}"#
}

@Test func cumulativeOnlySnapshotAfterTheCutoffCountsOnlyItsAdvanceInAColdScan() throws {
    let logs = try Logs()
    try logs.write(logs.codex, cumulative("2026-11-10T12:00:00Z", input: 900, output: 100))
    #expect(logs.store.scan(now: monthAgo).ledger.totals(.codex, from: .distantPast, until: monthAgo).total == 1000)
    try logs.append(logs.codex, cumulative("2026-12-12T19:45:00Z", input: 1000, output: 122) + "\n")
    let cold = LogStore(codex: logs.store.codex, claude: logs.store.claude)
    for store in [logs.store, cold] {
        #expect(store.scan(now: now).ledger.totals(.codex, from: .distantPast, until: now) == Tokens(input: 100, output: 22))
    }
}

// After a long pause a repeated token_count can precede the next full response record.
@Test func aRolloutWhoseRecordsPredateTheCutoffStillTreatsTokenCountAsAMirror() throws {
    let logs = try Logs()
    let stamp = "2026-12-12T19:45:00"
    try logs.write(logs.codex, record.replacingOccurrences(of: stamp, with: "2026-11-10T12:00:00"),
                   event.replacingOccurrences(of: stamp, with: "2026-11-10T12:00:00"))
    #expect(logs.store.scan(now: monthAgo).ledger.requests.count == 1)
    let next = record.replacingOccurrences(of: #""response""#, with: #""second""#)
    try logs.append(logs.codex, event + "\n" + next + "\n")
    let cold = LogStore(codex: logs.store.codex, claude: logs.store.claude)
    for store in [logs.store, cold] {
        #expect(store.scan(now: now).ledger.requests.map(\.tokens) == [Tokens(input: 10, writes: 7, reads: 83, output: 22)])
    }
}

@Test func selectedScansSkipUnselectedProvidersIncludingTheirQuotaEvents() throws {
    let logs = try Logs()
    try logs.write(logs.codex, record, event)
    try logs.write(logs.claude, claudeLine)
    #expect(logs.store.scan(now: now).ledger.requests.count == 2)
    let second = logs.store.scan(now: now, selected: [.claude])
    #expect(second.codexLimit == nil)
    #expect(second.ledger.requests.map(\.provider) == [.claude])
    #expect(second.errors.isEmpty && second.missing.isEmpty)
    let third = logs.store.scan(now: now, selected: [.codex])
    #expect(third.codexLimit?.weekly?.used == 52)
    #expect(third.ledger.requests.map(\.provider) == [.codex])
}

@Test func codexReconciliationRespectsIdentitiesAndMatchesEachResponseAtMostOnce() throws {
    let tagged = event.replacingOccurrences(of: #""info":{"#, with: #""info":{"response_id":"response","#)
    let older = tagged.replacingOccurrences(of: "19:45:00", with: "19:42:00")
    let other = tagged.replacingOccurrences(of: #""response""#, with: #""different""#)
    let model = event.replacingOccurrences(of: #""info":{"#, with: #""model":"gpt-b","info":{"#)
    let next = event.replacingOccurrences(of: #""total_tokens":122},"last_token_usage""#,
                                         with: #""total_tokens":244},"last_token_usage""#)
    let malformed = #"{"timestamp":"2026-12-12T19:45:00Z","type":"token_usage_record","payload":{"usage":{}}}"#
    let blank = record.replacingOccurrences(of: #""response""#, with: #""""#)
    let later = blank.replacingOccurrences(of: "19:45:00", with: "19:47:00")
    let alpha = #"{"type":"turn_context","payload":{"cwd":"/scratch/alpha"}}"#
    let beta = #"{"type":"turn_context","payload":{"cwd":"/scratch/beta"}}"#
    let cases: [([String], Int)] = [
        ([older, record], 1), ([other, record], 2), ([model, record], 2),
        ([event, next, record, record], 2), ([malformed, event], 1),
        ([blank, later], 2), ([alpha, event, beta, record], 2)
    ]
    for (lines, count) in cases {
        let logs = try Logs()
        try logs.write(logs.codex, lines.joined(separator: "\n"))
        #expect(logs.store.scan(now: now).ledger.requests.count == count)
    }
}
