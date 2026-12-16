import Foundation
import Testing
@testable import WeekpaceCore

private let anchor = Date(timeIntervalSince1970: 1_801_200_000)
private func check(_ used: Double, after seconds: Double, reset: Double = 9000,
                   origin: Origin = .codexCLI) -> Report {
    let t = anchor.addingTimeInterval(seconds)
    return Report(.codex, now: t, live: Reading(origin, t, Meter("Weekly", used, anchor.addingTimeInterval(reset))))
}

@Test func aLowerReadingDoesNotImplyThatTheWeekRolledOver() throws {
    var trend = RecentPace(.codex)
    trend.update(check(64, after: 0))
    let lower = check(12, after: 900)
    trend.update(lower)
    let note = try #require(trend.change(for: lower))
    #expect(note.previous == 64)
    #expect(note.current == 12)
    #expect(note.kind == .sameReset)
    #expect(trend.compare(lower) == .unavailable(.collecting))
    trend.update(lower)
    #expect(trend.change(for: lower) == note)
    let next = check(14, after: 1500)
    trend.update(next)
    #expect(trend.change(for: next) == note)
    #expect(trend.change(for: check(13, after: 1800, origin: .codexLog)) == nil)
}

@Test func aMovedResetAndAReachedResetHaveSeparateExplanations() throws {
    var trend = RecentPace(.codex)
    trend.update(check(64, after: 0))
    let shifted = check(22, after: 1200, reset: 12500)
    trend.update(shifted)
    #expect(trend.change(for: shifted)?.kind == .movedReset)
    let newer = check(18, after: 12400, reset: 12500)
    trend.update(newer)
    let refreshed = check(2, after: 12600, reset: 617300)
    trend.update(refreshed)
    #expect(trend.change(for: refreshed)?.kind == .newWeek)
    let late = check(3, after: 24000, reset: 617300)
    trend.update(late)
    #expect(trend.change(for: late) == nil)
}

@Test func noMeterChangeIsAttributedToAnotherSourceOrAnOlderObservation() {
    var trend = RecentPace(.codex)
    trend.update(check(85, after: 0))
    let log = check(4, after: 300, origin: .codexLog)
    trend.update(log)
    #expect(trend.change(for: log) == nil)
    let next = check(88, after: 600)
    trend.update(next)
    // A slow response arrives at the current clock time with an older observation.
    let delayed = check(1, after: 100)
    trend.update(Report(.codex, now: next.now, live: delayed.reading))
    #expect(trend.change(for: next) == nil)
}
