import Foundation
import Testing
@testable import WeekpaceCore

func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
let now = instant("2026-12-12T21:00:00Z")
let end = instant("2026-12-14T01:00:00Z")

@Test func paceUsesRemainingTimeInTheActualWindow() throws {
    let pace = try #require(Pace.calculate(Meter("All", 43, end), now: now))
    #expect(abs(pace.expected - 83.3333) < 0.001)
    #expect(pace.remaining == 57)
    #expect(abs(pace.nextDay - 48.8571) < 0.001)
    #expect(abs((pace.projected ?? 0) - 51.6) < 0.001)
}
@Test func lastHoursCannotSuggestSpendingMoreThanRemaining() throws {
    let pace = try #require(Pace.calculate(Meter("All", 80, end), now: end.addingTimeInterval(-60)))
    #expect(pace.nextDay == 20)
    let full = try #require(Pace.calculate(Meter("All", 100, end), now: now))
    #expect(full.nextDay == 0)
}
@Test func suppressProjectionOnNewWindowAndRejectInvalidReadings() throws {
    let early = try #require(Pace.calculate(Meter("All", 1, now.addingTimeInterval(604700)), now: now))
    #expect(early.projected == nil)
    for value in [Meter("All", 43, now), Meter("All", 1, now.addingTimeInterval(605000)), Meter("All", -7, end), Meter("All", .nan, end)] {
        #expect(Pace.calculate(value, now: now) == nil)
    }
}
@Test func windowsAreHalfOpenAndIncludeEachTokenCategoryOnce() {
    let ledger = Ledger([
        Request(.claude, now.addingTimeInterval(-1), "a", Tokens(reads: 5000)),
        Request(.claude, now, "a", Tokens(input: 10, writes: 2, reads: 80, output: 8)),
        Request(.codex, now, "x", Tokens(reads: 10)),
        Request(.claude, now.addingTimeInterval(5), "b", Tokens(input: 3, output: 4)),
        Request(.claude, end, "c", Tokens(input: 9))
    ])
    let sum = ledger.totals(.claude, from: now, until: end)
    #expect(sum.total == 107)
    #expect(sum.input == 13)
    #expect(sum.output == 12)
}
@Test func chartUsesLocalMidnightIncludingShortDaysAndZeroes() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let ledger = Ledger([
        Request(.codex, instant("2026-03-08T07:59:59Z"), "a", Tokens(input: 1)),
        Request(.codex, instant("2026-03-08T08:00:00Z"), "a", Tokens(input: 2)),
        Request(.claude, instant("2026-03-09T06:59:59Z"), "a", Tokens(reads: 3)),
        Request(.codex, instant("2026-03-09T07:00:00Z"), "a", Tokens(input: 4)),
        Request(.codex, instant("2026-03-09T18:00:00Z"), "a", Tokens(input: 99))
    ])
    let days = ledger.days(4, now: instant("2026-03-09T12:00:00Z"), calendar: cal)
    #expect(days.map { $0.codex.total } == [0,1,2,4])
    #expect(days.map { $0.claude.total } == [0,0,3,0])
}

@Test func checkpointAddsTheDailyShareAndStopsAtFullUsage() throws {
    let first = try #require(Pace.calculate(Meter("All", 43, end), now: now))
    #expect(abs(first.targetUsed - 91.85714) < 0.0001)
    let final = try #require(Pace.calculate(Meter("All", 68, end), now: end.addingTimeInterval(-43000)))
    #expect(final.targetUsed == 100)
    let empty = try #require(Pace.calculate(Meter("All", 0, end), now: end.addingTimeInterval(-604800)))
    #expect(abs(empty.targetUsed - 14.285714) < 0.0001)
}
