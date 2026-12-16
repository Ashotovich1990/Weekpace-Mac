import Foundation
import Testing
@testable import WeekpaceCore

// Synthetic times only. Uses `now`, `end` and `instant` from UsageTests.swift.

/// A limit the panel shows but the parser can't finish must not disappear and unblock the plan.
@Test func partialPanelWithAFullSessionIsNeverRecommended() {
    let week = "Current week (all models)\n43% used\nResets Dec 13 at 5pm (America/Los_Angeles)"
    let complete = "Current session\n100% used\nResets 4:00pm (America/Los_Angeles)\n" + week
    let full = Report(.claude, now: now, live: Claude.parse(complete, now: now))
    #expect(full.blocked)
    #expect(Report.priority([full]) == nil)
    // Same panel mid-redraw: the session reset row is cleared, so its 100% can't be placed on a clock.
    let partial = "Current session\n100% used\n\n" + week
    #expect(Claude.parse(partial, now: now) == nil)
    let next = Report(.claude, now: now, live: Claude.parse(partial, now: now))
    #expect(Report.priority([next]) == nil)
}

/// 2026-11-01 01:45 PDT, first pass of the repeated hour. The only future "1:30am" within 5 hours is 01:30 PST.
@Test func fallBackRepeatedHourKeepsTheLaterSessionReset() throws {
    let t = instant("2026-11-01T08:45:00Z")
    let screen = """
        Current session
        100% used
        Resets 1:30am (America/Los_Angeles)
        Current week (all models)
        43% used
        Resets Nov 3 at 5pm (America/Los_Angeles)
        """
    let reading = try #require(Claude.parse(screen, now: t))
    #expect(reading.weekly?.reset == instant("2026-11-04T01:00:00Z"))
    #expect(reading.extras.first?.reset == instant("2026-11-01T09:30:00Z"))
    #expect(Report.priority([Report(.claude, now: t, live: reading)]) == nil)
}

@Test func clockChangesPreserveExactWallTimeAndRejectSpringGap() {
    let autumn = "Current session\n100% used\nResets 1:30am (America/Los_Angeles)"
    for (time, expected) in [
        ("2026-11-01T08:10:00Z", "2026-11-01T08:30:00Z"),
        ("2026-11-01T09:10:00Z", "2026-11-01T09:30:00Z")
    ] {
        let reading = Claude.parse(autumn, now: instant(time))
        #expect(reading?.extras.first?.reset == instant(expected))
    }
    let spring = "Current session\n100% used\nResets 2:30am (America/Los_Angeles)"
    #expect(Claude.parse(spring, now: instant("2026-03-08T09:10:00Z")) == nil)
}

@Test func ignoreIncompleteOrConflictingMeterReadingsWhileScreenSettles() {
    let week = "Current week (all models)\n57% used\nResets Dec 13 at 5pm (America/Los_Angeles)"
    for header in ["Current session", "Current week (Fable)"] {
        for fragment in ["100% used", "0% remaining\nResets soon", "101% used", "Resets 2pm (America/Los_Angeles)"] {
            #expect(Claude.parse("\(week)\n\(header)\n\(fragment)", now: now) == nil)
        }
    }
    let duplicate = week + "\n" + week.replacingOccurrences(of: "57%", with: "100%")
    #expect(Claude.parse(duplicate, now: now) == nil)
    #expect(Claude.parse(week, now: now)?.weekly?.used == 57)
}

/// Session and week end at the same instant. At the boundary nothing from the old week may survive.
@Test func sessionAndWeekResettingTogetherLeaveNothingFromTheOldWeek() {
    let reading = Reading(.claudeCLI, end.addingTimeInterval(-600), Meter("All models", 40, end),
                          extras: [Meter("5-hour", 100, end, seconds: 18000), Meter("Fable", 100, end)])
    let before = Report(.claude, now: end.addingTimeInterval(-1), live: reading)
    #expect(before.blocked && before.weekly?.used == 40)
    #expect(Report.priority([before]) == nil)
    for t in [end, end.addingTimeInterval(1)] {
        let after = Report(.claude, now: t, live: reading)
        #expect(after.weekly == nil && after.pace == nil && after.extras.isEmpty && !after.blocked)
        #expect(PaceWindow.all(in: after).isEmpty)
        #expect(Report.priority([after]) == nil)
    }
}

/// Board hands `scan.codexLimit` to every provider. Fallback may only pick a newer reading of the same provider.
@Test func fallbackOnlyUsesANewerReadingFromTheSameProvider() {
    let log = Reading(.codexLog, now.addingTimeInterval(-60), Meter("Weekly", 20, end))
    let claude = Report(.claude, now: now, live: Reading(.claudeCLI, now.addingTimeInterval(-900),
                        Meter("All models", 90, end)), log: log, issue: .timeout)
    #expect(claude.reading?.origin == .claudeCLI && claude.weekly?.used == 90 && claude.stale)
    #expect(Report(.claude, now: now, log: log).weekly == nil)
    let cli = Reading(.codexCLI, now.addingTimeInterval(-900), Meter("Weekly", 70, end))
    let newer = Report(.codex, now: now, live: cli, log: log, issue: .timeout)
    #expect(newer.reading?.origin == .codexLog && newer.weekly?.used == 20 && !newer.stale)
    let older = Report(.codex, now: now, live: cli,
                       log: Reading(.codexLog, now.addingTimeInterval(-1200), Meter("Weekly", 65, end)), issue: .timeout)
    #expect(older.reading?.origin == .codexCLI && older.stale)
    let ahead = Reading(.codexCLI, now.addingTimeInterval(120), Meter("Weekly", 5, end))
    #expect(Report(.codex, now: now, live: ahead, log: log).reading?.origin == .codexLog)
    #expect(Report.priority([claude, older]) == nil)
    #expect(Report.priority([claude, newer]) == .codex)
}
