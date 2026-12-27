import Foundation
import Testing
@testable import WeekpaceCore

private let checked = Date(timeIntervalSince1970: 1_800_000_000)
private func payload(_ buckets: String, status: String = "SUCCESS") -> Data {
    Data("""
    {"status":"\(status)","usage":{"total_tokens":0},"command":{"name":"usage","data":{"groups":[
      {"name":"Claude and GPT","buckets":[{"id":"other-weekly","window":"weekly","remaining_fraction":0.05,"reset_time":"2027-01-17T12:00:00Z"}]},
      {"name":"Gemini Models","buckets":[\(buckets)]}
    ]}}}
    """.utf8)
}

private let weekly = #"{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.875,"reset_time":"2027-01-17T12:00:00Z"}"#
private let short = #"{"id":"gemini-5h","window":"5h","remaining_fraction":0.625,"reset_time":"2027-01-15T11:00:00.125Z"}"#

@Test func geminiUsesOnlyTheGeminiQuotaAndConvertsRemainingToUsed() throws {
    let reading = try Gemini.parse(payload("\(short),\(weekly)"), now: checked)
    #expect(reading.origin == .geminiCLI)
    #expect(reading.observed == checked)
    #expect(reading.weekly == Meter("Weekly", 12.5, Date(timeIntervalSince1970: 1_800_187_200)))
    #expect(reading.extras == [Meter("5-hour", 37.5, Date(timeIntervalSince1970: 1_800_010_800.125), seconds: 18_000)])
    let report = Report(.gemini, now: checked, live: reading)
    #expect(report.pace?.remaining == 87.5)
    #expect(Report.priority([report]) == .gemini)
    #expect(report.blocked == false)
    #expect(Report(.claude, now: checked, log: reading).weekly == nil)
    #expect(Report(.claude, now: checked, live: reading).weekly == nil)
    #expect(Report(.codex, now: checked, log: reading).weekly == nil)
}

@Test func geminiHandlesFullEmptyAndExhaustedShortWindows() throws {
    let buckets = short.replacingOccurrences(of: "0.625", with: "0") + "," + weekly.replacingOccurrences(of: "0.875", with: "1")
    let reading = try Gemini.parse(payload(buckets), now: checked)
    #expect(reading.weekly?.used == 0)
    let report = Report(.gemini, now: checked, live: reading)
    #expect(report.blocked)
    #expect(report.hourlyTarget == nil)
    let exhausted = try Gemini.parse(payload(weekly.replacingOccurrences(of: "0.875", with: "0")), now: checked)
    #expect(exhausted.weekly?.used == 100)
    #expect(exhausted.extras.isEmpty)
    let tiny = try Gemini.parse(payload(weekly.replacingOccurrences(of: "0.875", with: "0.9987654321")), now: checked)
    #expect(abs((tiny.weekly?.used ?? 0) - 0.12345679) < 0.000001)
}

@Test func geminiRejectsUnknownGroupsInvalidDataAndStaleOrConflictingMeters() throws {
    let invalid = ["",short,weekly + "," + weekly,weekly.replacingOccurrences(of: "gemini-weekly", with: "other-weekly"),
                   weekly.replacingOccurrences(of: "weekly\"", with: "daily\""),
                   weekly.replacingOccurrences(of: "01-17", with: "01-02"),
                   weekly.replacingOccurrences(of: "01-17", with: "02-17"),
                   weekly.replacingOccurrences(of: "0.875", with: "true"),
                   weekly.replacingOccurrences(of: "0.875", with: "-1"),
                   weekly.replacingOccurrences(of: "0.875", with: "1.25")]
    for entry in invalid {
        #expect(throws: LimitIssue.unexpected) { try Gemini.parse(payload(entry), now: checked) }
    }
    #expect(throws: LimitIssue.unexpected) { try Gemini.parse(payload(weekly, status: "ERROR"), now: checked) }
    #expect(throws: LimitIssue.unexpected) { try Gemini.parse(Data("{}".utf8), now: checked) }
    #expect(throws: LimitIssue.signedOut) {
        try Gemini.parse(Data(#"{"status":"ERROR","response":"Please run agy login to continue."}"#.utf8), now: checked)
    }
}

@Test func geminiChecksStaySeparateAcrossPaceAndSavedHistory() throws {
    let first = try Gemini.parse(payload(weekly), now: checked)
    let later = checked.addingTimeInterval(4000)
    let next = try Gemini.parse(payload(weekly.replacingOccurrences(of: "0.875", with: "0.25")), now: later)
    let r = Report(.gemini, now: checked, live: first)
    let s = Report(.gemini, now: later, live: next)
    var trend = RecentPace(.gemini)
    trend.update(r)
    trend.update(s)
    guard case .measured = trend.compare(s) else { Issue.record("Missing Gemini pace comparison"); return }
    let end = try #require(first.weekly?.reset)
    var history = WeekHistory()
    history.update([r], now: checked)
    history.update([s, Report(.claude, now: later, live: next)], now: later)
    let saved = WeekHistory(data: history.data, now: end)
    #expect(saved.finished(.gemini, now: end).map(\.used) == [75])
    #expect(saved.finished(.codex, now: end).isEmpty)
    #expect(saved.finished(.claude, now: end).isEmpty)
}

@Test func tightSessionPausesRecommendationsWithoutExhaustingTheWeek() throws {
    for fraction in ["0.1", "0.005455", "0"] {
        let session = short.replacingOccurrences(of: "0.625", with: fraction)
        let reading = try Gemini.parse(payload("\(session),\(weekly)"), now: checked)
        let r = Report(.gemini, now: checked, live: reading)
        #expect(r.sessionWarning != nil)
        #expect(r.pace?.remaining == 87.5)
        #expect(r.blocked == (fraction == "0"))
        #expect(Report.priority([r]) == nil)
        let open = Report(.codex, now: checked, live: Reading(.codexCLI, checked, reading.weekly))
        #expect(Report.priority([r, open]) == .codex)
    }
}

@Test func sessionWarningIgnoresModelWeeksExpiredAndStaleLimits() {
    let reset = checked.addingTimeInterval(1800)
    func report(_ used: Double, at now: Date = checked, age: Double = 0) -> Report {
        Report(.claude, now: now, live: Reading(.claudeCLI, now.addingTimeInterval(-age),
            Meter("Weekly", 40, checked.addingTimeInterval(86400)), extras: [
                Meter("Fable", 100, reset), Meter("5-hour", used, reset, seconds: 18000)]))
    }
    #expect(report(98).sessionWarning?.name == "5-hour")
    #expect(report(98, age: 1801).sessionWarning == nil)
    #expect(report(98, at: reset.addingTimeInterval(1)).sessionWarning == nil)
    #expect(report(89.99).sessionWarning == nil)
    #expect(Report.priority([report(89.99)]) == .claude)
}
