import Foundation
import Testing
@testable import WeekpaceCore

@Test func reportsUseTheFreshestReadingAndRespectRealResetBoundaries() {
    let cached = Reading(.codexCLI, now.addingTimeInterval(-10), Meter("All", 8, end))
    let latest = Reading(.codexLog, now, Meter("All", 11, end))
    let start = instant("2026-12-07T01:00:00Z")
    let data = Ledger([
        Request(.codex, start.addingTimeInterval(-1), "x", Tokens(input: 800)),
        Request(.codex, start, "y", Tokens(input: 5)),
        Request(.codex, now.addingTimeInterval(-300), "y", Tokens(reads: 300)),
        Request(.codex, now.addingTimeInterval(-20), "z", Tokens(reads: 40)),
        Request(.claude, now, "y", Tokens(output: 9))
    ])
    let panel = Report(.codex, now: now, ledger: data, live: cached, log: latest)
    #expect(panel.weekly?.used == 11)
    #expect(panel.tokens.total == 345)
    #expect(panel.models.map(\.tokens.total) == [305,40])
    #expect(panel.start == start)
}
@Test func expiredReadingsFallBackToRollingTokensWithoutFakePercent() {
    let old = Reading(.claudeCLI, now.addingTimeInterval(-7000), Meter("All", 60, now.addingTimeInterval(-60)))
    let data = Ledger([Request(.claude, now.addingTimeInterval(-500), "x", Tokens(output: 9))])
    let panel = Report(.claude, now: now, ledger: data, live: old, issue: .timeout)
    #expect(panel.weekly == nil)
    #expect(panel.pace == nil)
    #expect(panel.issue == .timeout)
    #expect(panel.start == instant("2026-12-05T21:00:00Z"))
    #expect(panel.tokens.output == 9)
}
@Test func priorityChoosesTheMostUrgentAvailableAllowance() {
    let slow = Report(.codex, now: now, live: Reading(.codexCLI, now, Meter("All", 1, now.addingTimeInterval(500000))))
    let urgent = Report(.claude, now: now, live: Reading(.claudeCLI, now, Meter("All", 43, end), extras: [Meter("Fable", 100, end)]))
    #expect(Report.priority([slow,urgent]) == .claude)
    let blocked = Report(.claude, now: now, live: Reading(.claudeCLI, now, Meter("All", 43, end), extras: [Meter("5-hour", 100, now.addingTimeInterval(1000), seconds: 18000)]))
    #expect(blocked.blocked)
    #expect(Report.priority([blocked,slow]) == .codex)
}
@Test func staleAndFullAllowancesAreNeverRecommended() {
    let full = Report(.claude, now: now, live: Reading(.claudeCLI, now, Meter("All", 100, end)))
    let stale = Report(.codex, now: now, live: Reading(.codexCLI, now.addingTimeInterval(-10800), Meter("All", 20, end)))
    let failed = Report(.claude, now: now, live: Reading(.claudeCLI, now.addingTimeInterval(-900), Meter("All", 30, end)), issue: .timeout)
    #expect(stale.stale)
    #expect(failed.stale)
    #expect(Report.priority([full,stale,failed]) == nil)
}
@Test func chartMetricSubtractsOnlyCacheReads() {
    let t = Tokens(input: 10, writes: 4, reads: 1000, output: 6)
    #expect(Metric.total.count(t) == 1020)
    #expect(Metric.fresh.count(t) == 20)
    #expect(Metric.output.count(t) == 6)
}
