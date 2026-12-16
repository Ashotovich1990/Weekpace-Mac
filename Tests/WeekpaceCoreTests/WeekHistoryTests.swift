import Foundation
import Testing
@testable import WeekpaceCore

struct WeekHistoryTests {
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)
    private let week: TimeInterval = 604800
    private func record(_ used: Double, _ observed: Date, _ reset: Date,
                        provider: Provider = .claude, origin: Origin = .claudeCLI,
                        extras: [Meter] = [], age: TimeInterval = 0, failure: Bool = false) -> Report {
        Report(provider, now: observed.addingTimeInterval(age),
               live: Reading(origin, observed, Meter("Total", used, reset), extras: extras),
               issue: failure ? .timeout : nil)
    }

    @Test func latestReadingSurvivesAResetWithoutEstimatingAWeekEnd() throws {
        let earlier = reference.addingTimeInterval(-3600)
        let last = reference.addingTimeInterval(-120)
        var h = WeekHistory()
        h.update([record(91, earlier, reference)], now: earlier)
        h.update([record(88.5, last, reference)], now: last)
        h.update([record(96, earlier, reference)], now: last)
        #expect(h.finished(.claude, now: last).isEmpty)
        let saved: Data = try #require(h.data)
        let restored = WeekHistory(data: saved, now: reference)
        let rows = restored.finished(.claude, now: reference)
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.used == 88.5)
        #expect(row.observed == last)
        #expect(row.reset == reference)
        #expect(row.scope == .claude)
        #expect(restored.finished(.codex, now: reference).isEmpty)
    }

    @Test func distinctWeeklyMetersAreNeverSummedOrSubstituted() throws {
        let now = reference.addingTimeInterval(-300)
        let later = reference.addingTimeInterval(1200)
        var h = WeekHistory()
        h.update([
            record(61, now, reference, extras: [
                Meter("Fable", 100, later), Meter("5-hour", 100, reference, seconds: 18000),
                Meter("Private name must not appear", 70, reference)]),
            record(12, now, reference, provider: .codex, origin: .codexLog)
        ], now: now)
        #expect(h.finished(.claude, now: reference).map(\.used) == [61])
        #expect(h.finished(.claude, now: later).map(\.used) == [100, 61])
        #expect(h.finished(.codex, now: later).map(\.used) == [12])
        let encoded = String(decoding: try #require(h.data), as: UTF8.self)
        #expect(!encoded.contains("Private name"))
        #expect(!encoded.contains("5-hour"))
        #expect(!encoded.contains("Total"))
    }

    @Test func ignoresInvalidOrStaleReadingsAndRestoresNoFutureCheck() throws {
        let t = reference.addingTimeInterval(-3600)
        var h = WeekHistory()
        h.update([
            record(12, t, reference, origin: .codexCLI),
            record(45, t, reference, age: 1801),
            record(46, t, reference, failure: true),
            record(.nan, t, reference), record(-1, t, reference), record(120, t, reference),
            record(67, reference, reference),
            record(34, t, reference.addingTimeInterval(week))
        ], now: reference)
        #expect(h.finished(.claude, now: reference).isEmpty)
        h.update([record(80, t, reference)], now: t)
        #expect(WeekHistory(data: h.data, now: t.addingTimeInterval(-1)).finished(.claude, now: reference).isEmpty)
        #expect(WeekHistory(data: Data([1, 2, 3]), now: t) == WeekHistory())
    }

    @Test func retainsFourFinishedWeeksAndOneInProgress() throws {
        var h = WeekHistory()
        for n in 0..<8 {
            let reset = reference.addingTimeInterval(week * Double(n))
            let t = reset.addingTimeInterval(-3600)
            h.update([record(Double(n), t, reset)], now: t)
        }
        let last = reference.addingTimeInterval(week * 7)
        #expect(h.finished(.claude, now: last.addingTimeInterval(-30)).map(\.used) == [6,5,4,3])
        #expect(h.finished(.claude, now: last).map(\.used) == [7,6,5,4])
        let after = last.addingTimeInterval(week * 4 + 1)
        #expect(WeekHistory(data: h.data, now: after) == WeekHistory())
    }

    @Test func aChangedActiveResetReplacesTheOpenWindow() {
        var h = WeekHistory()
        let first = reference.addingTimeInterval(-3000)
        let next = first.addingTimeInterval(90)
        let corrected = reference.addingTimeInterval(60)
        h.update([record(97, first, reference)], now: first)
        h.update([record(98, next, corrected)], now: next)
        #expect(h.finished(.claude, now: reference).isEmpty)
        #expect(h.finished(.claude, now: corrected).map(\.used) == [98])
    }
}
