import Foundation
import Testing
@testable import WeekpaceCore

struct WeekHistoryEdgeTests {
    private let reset = Date(timeIntervalSince1970: 1_800_000_000)
    private let week: TimeInterval = 604800

    private func claude(_ used: Double, at observed: Date, resets: Date) -> Report {
        Report(.claude, now: observed, live: Reading(.claudeCLI, observed, Meter("All models", used, resets)))
    }
    private func utc(_ text: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: text))
    }

    /// RefreshPlan checks again on the first tick after the stored reset. The provider still shows
    /// the same week, with its reset moved two minutes later. These checks belong to one week.
    @Test func aResetMovedLaterAndSeenAfterTheOldResetIsStillOneOpenWeek() {
        let checked = reset.addingTimeInterval(-3000)
        let forced = reset.addingTimeInterval(15)
        let corrected = reset.addingTimeInterval(120)
        var h = WeekHistory()
        h.update([claude(97, at: checked, resets: reset)], now: checked)
        h.update([claude(98, at: forced, resets: corrected)], now: forced)
        #expect(h.finished(.claude, now: forced).isEmpty)
        #expect(h.finished(.claude, now: corrected).map(\.used) == [98])
    }

    /// The panel's "1:30am" is the second (PST) 1:30. Claude.parse picks the first 1:30 while it is
    /// still ahead, then resolves the same text to PST just after it, as ResetTests documents.
    @Test func fallBackRepeatedResetHourIsNotListedAsTwoWeeks() throws {
        func panel(_ used: Int) -> String {
            "Current week (all models)\n\(used)% used\nResets Nov 1 at 1:30am (America/Los_Angeles)"
        }
        let before = try utc("2026-10-31T20:00:00Z")
        let forced = try utc("2026-11-01T08:30:20Z")
        let pdt = try utc("2026-11-01T08:30:00Z")
        let pst = try utc("2026-11-01T09:30:00Z")
        let first = try #require(Claude.parse(panel(95), now: before))
        let second = try #require(Claude.parse(panel(96), now: forced))
        #expect(first.weekly?.reset == pdt)
        #expect(second.weekly?.reset == pst)
        var h = WeekHistory()
        h.update([Report(.claude, now: before, live: first)], now: before)
        h.update([Report(.claude, now: forced, live: second)], now: forced)
        #expect(h.finished(.claude, now: forced).isEmpty)
        #expect(h.finished(.claude, now: pst.addingTimeInterval(60)).map(\.used) == [96])
    }

    @Test func aRepeatedTimestampCanCorrectBothUsageAndReset() {
        let now = reset.addingTimeInterval(-100)
        let shifted = reset.addingTimeInterval(10)
        var h = WeekHistory()
        h.update([claude(80, at: now, resets: reset)], now: now)
        h.update([claude(75, at: now, resets: shifted)], now: now)
        #expect(h.finished(.claude, now: reset).isEmpty)
        #expect(h.finished(.claude, now: shifted).map(\.used) == [75])
    }

    @Test func explicitModelOnlyLabelsDoNotAdmitCombinedOrArbitraryText() {
        let t = reset.addingTimeInterval(-60)
        let reading = Reading(.claudeCLI, t, Meter("All models", 75, reset), extras: [
            Meter("Sonnet only", 72, reset),
            Meter("OPUS ONLY", 43, reset),
            Meter("Fable and Sonnet", 5, reset),
            Meter("Fable only details", 6, reset)
        ])
        var h = WeekHistory()
        h.update([Report(.claude, now: t, live: reading)], now: t)
        #expect(h.finished(.claude, now: reset).map(\.scope) == [.claude, .opus, .sonnet])
    }

    /// A new week stays separate even when its first usage reading is higher.
    @Test(arguments: [2.0, 40.0])
    func theNextWeekStaysSeparateDespiteSmallResetDrift(nextUsed: Double) {
        let last = reset.addingTimeInterval(-3 * 86400)
        let next = reset.addingTimeInterval(3 * 86400)
        var h = WeekHistory()
        h.update([claude(5, at: last, resets: reset)], now: last)
        h.update([claude(nextUsed, at: next, resets: reset.addingTimeInterval(week - 2))], now: next)
        #expect(h.finished(.claude, now: next).map(\.used) == [5])
    }
}
