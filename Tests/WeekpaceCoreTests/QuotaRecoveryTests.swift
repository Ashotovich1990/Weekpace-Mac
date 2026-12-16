import Foundation
import Testing
@testable import WeekpaceCore

private let activeWeek = "Current week (all models)\n43% used\nResets Dec 13 at 5pm (America/Los_Angeles)"

@Test func idleClaudeRowsLeaveTheAccountWeekUsableWithoutInventingAClock() throws {
    for session in [
        "0% used",
        "0% used\nStarts when a message is sent",
        "Starts with your first message · 0% used",
        "Starts when you send your first message",
        "100% remaining\nStarts with your first message"
    ] {
        let panel = "Current session\n" + session + "\n" + activeWeek
            + "\nCurrent week (Sonnet only)\n0% used\nStarts when a message is sent"
        let reading = try #require(Claude.parse(panel, now: now))
        #expect(reading.weekly == Meter("All models", 43, end))
        #expect(reading.extras.isEmpty)
        #expect(Report.priority([Report(.claude, now: now, live: reading)]) == .claude)
    }
    let withReset = "Current session\n0% used\nResets 4pm (America/Los_Angeles)\n" + activeWeek
    #expect(Claude.parse(withReset, now: now)?.extras.first?.used == 0)
}

@Test func missingOrContradictoryClaudeRowsDoNotSilentlyUnblockAPlan() {
    let idle = "Current session\n0% used\nStarts when a message is sent"
    for fragment in ["", "1% used", "0% left", "0% used\nResets soon", "100% used\nStarts with your first message",
                     "90% used · 0% used", "0% used\n100% used", "0% used\nLoading usage…",
                     "0% used · Resets soon", "85%\nStarts when a message is sent", "0% used\n90% rem",
                     "0% used\nResets 4pm (America/Los_Angeles)\nStarts when a message is sent",
                     "0% used\nCurrent session\n100% used\nResets 4pm (America/Los_Angeles)"] {
        #expect(Claude.parse("Current session\n" + fragment + "\n" + activeWeek, now: now) == nil)
    }
    #expect(Claude.parse(idle, now: now) == nil)
    #expect(Claude.parse(idle + "\nCurrent week (all models)\n0% used", now: now) == nil)
}

private func googleQuota(short: String, weekly: String = #""reset_time":"2026-12-14T01:00:00Z""#) -> Data {
    Data("""
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[
      {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,\(weekly)},
      {"id":"gemini-5h","window":"5h",\(short)}
    ]}]}}}
    """.utf8)
}

@Test func unusedGeminiSessionWithoutAClockPreservesTheWeeklyReading() throws {
    for fragment in ["", #","reset_time":null"#, #","reset_time":"2026-12-12T20:59:00Z""#] {
        let raw = googleQuota(short: #""remaining_fraction":1"# + fragment)
        let reading = try Gemini.parse(raw, now: now)
        #expect(reading.weekly == Meter("Weekly", 25, end))
        #expect(reading.extras.isEmpty)
    }
    let valid = googleQuota(short: #""remaining_fraction":1,"reset_time":"2026-12-12T23:00:00Z""#)
    #expect(try Gemini.parse(valid, now: now).extras.first?.used == 0)
}

@Test func activeAndMalformedGeminiLimitsStillRequireValidClocks() {
    for fragment in [#""remaining_fraction":0"#, #""remaining_fraction":0.9999"#,
                     #""remaining_fraction":1,"reset_time":"broken""#,
                     #""remaining_fraction":1,"reset_time":"2026-12-14T01:00:00Z""#] {
        #expect(throws: LimitIssue.unexpected) { try Gemini.parse(googleQuota(short: fragment), now: now) }
    }
    let missing = googleQuota(short: #""remaining_fraction":1"#, weekly: #""reset_time":null"#)
    #expect(throws: LimitIssue.unexpected) { try Gemini.parse(missing, now: now) }
}

@Test func aSignedOutAccountNeverGetsAWeeklyTargetFromALocalLog() throws {
    let log = Reading(.codexLog, now.addingTimeInterval(-60), Meter("Weekly", 25, end))
    let denied = Report(.codex, now: now, log: log, issue: .signedOut)
    #expect(denied.stale && denied.hourlyTarget == nil)
    #expect(denied.weekly?.used == 25)
    #expect(Report.priority([denied]) == nil)
    var history = WeekHistory()
    history.update([denied], now: now)
    #expect(history.data == nil)
    let transient = Report(.codex, now: now, log: log, issue: .timeout)
    #expect(!transient.stale && transient.hourlyTarget != nil)
}

@Test func partialCodexBucketsFailTheRefreshInsteadOfClearingALastGoodReading() throws {
    func parse(_ other: String) -> Reading? {
        let raw = #"{"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":1797116400},"secondary":\#(other)}}}"#
        return Codex.parse(Data(raw.utf8), now: now)
    }
    for bad in [#"{"usedPercent":53,"windowDurationMins":10080}"#,
                #"{"usedPercent":true,"windowDurationMins":10080,"resetsAt":1797627600}"#,
                #"{"windowDurationMins":10080,"resetsAt":1797627600}"#,
                #"{"usedPercent":53,"windowDurationMins":10080,"resetsAt":"invalid"}"#,
                #"{"usedPercent":53,"windowDurationMins":10080,"resetsAt":123}"#] {
        #expect(parse(bad) == nil)
    }
    let shortOnly = try #require(parse("null"))
    #expect(shortOnly.weekly == nil && shortOnly.extras.first?.used == 10)
    let unknown = Data(#"{"result":{"rateLimits":{}}}"#.utf8)
    #expect(Codex.parse(unknown, now: now) == nil)
}

@Test func codexDistinguishesIdleAndBrokenShortWindows() throws {
    func read(_ short: String) -> Reading? {
        let raw = #"{"result":{"rateLimits":{"primary":\#(short),"secondary":{"usedPercent":53,"windowDurationMins":10080,"resetsAt":1797627600}}}}"#
        return Codex.parse(Data(raw.utf8), now: now)
    }
    for fragment in ["null", #"{"usedPercent":0,"windowDurationMins":300}"#,
                     #"{"usedPercent":0,"windowDurationMins":300,"resetsAt":null}"#,
                     #"{"usedPercent":0,"windowDurationMins":300,"resetsAt":123}"#] {
        let reading = try #require(read(fragment))
        #expect(reading.weekly?.used == 53 && reading.extras.isEmpty)
    }
    for broken in [#"{"usedPercent":0.1,"windowDurationMins":300}"#,
                   #"{"usedPercent":0,"windowDurationMins":true}"#,
                   #"{"usedPercent":0,"windowDurationMins":300,"resetsAt":"?"}"#,
                   #"{"usedPercent":6,"windowDurationMins":10080,"resetsAt":1797627600}"#] {
        #expect(read(broken) == nil)
    }
}
