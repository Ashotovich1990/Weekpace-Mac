import Foundation
import Testing
@testable import WeekpaceCore

@Test func historyIncludesEachRequestOnceOnTheCorrectClock() {
    let week: TimeInterval = 7 * 86400
    let start = end.addingTimeInterval(-week)
    func sample(_ time: Date, _ n: Int) -> Request {
        Request(.claude, time, "opus", Tokens(input: n, reads: 2, output: n), folder: "work")
    }
    let ledger = Ledger([
        sample(now.addingTimeInterval(1), 9), sample(now, 1), sample(start, 1),
        sample(start.addingTimeInterval(-0.01), 2), sample(start.addingTimeInterval(-week), 2),
        sample(start.addingTimeInterval(-week - 0.01), 3), sample(start.addingTimeInterval(-3*week), 4),
        sample(start.addingTimeInterval(-3*week - 1), 9),
        Request(.codex, now, "gpt", Tokens(output: 100), folder: "work")
    ])
    let report = Report(.claude, now: now, ledger: ledger, live: Reading(.claudeCLI, now, Meter("All models", 57, end)))
    let weeks = report.activity
    #expect(weeks.count == 4)
    #expect(weeks.map(\.tokens.output) == [2, 4, 3, 4])
    #expect(weeks.first?.tokens == report.tokens)
    #expect(weeks.first?.start == report.start)
    #expect(weeks.first?.end == now)
    #expect(weeks.last?.end == start.addingTimeInterval(-2 * week))
    #expect(weeks.flatMap(\.folders).allSatisfy { $0.name == "work" })
    #expect(weeks.allSatisfy { w in w.folders.map(\.tokens).reduce(Tokens(), +) == w.tokens })
}
@Test func missingProviderWeekUsesFourRollingPeriodsWithNoFictionalLimit() {
    let ledger = Ledger([Request(.codex, now, "gpt", Tokens(output: 97))])
    let report = Report(.codex, now: now, ledger: ledger)
    #expect(report.weekly == nil)
    #expect(report.activity.map(\.tokens.output) == [97, 0, 0, 0])
    #expect(report.activity.first?.start == now.addingTimeInterval(-7*86400))
    #expect(report.activity.last?.start == now.addingTimeInterval(-28*86400))
}
