import Foundation
import Testing
@testable import WeekpaceCore

// Synthetic times only. The week resets 100 hours after `start`, so the required pace is easy to check.

private extension RecentPace.Outcome {
    var comparison: RecentPace.Comparison? {
        if case .measured(let c) = self { return c }
        return nil
    }
}

struct RecentPaceTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var reset: Date { at(100) }

    private func at(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }
    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0001 }

    /// A Claude report for a reading observed at `hours`, built `age` hours later.
    private func claude(_ used: Double, _ hours: Double, age: Double = 0, reset: Date? = nil,
                        name: String = "All models", extras: [Meter] = [], issue: LimitIssue? = nil) -> Report {
        let reading = Reading(.claudeCLI, at(hours), Meter(name, used, reset ?? self.reset), extras: extras)
        return Report(.claude, now: at(hours + age), live: reading, issue: issue)
    }
    private func codex(_ used: Double, _ hours: Double, _ origin: Origin) -> Report {
        let reading = Reading(origin, at(hours), Meter("Weekly", used, reset))
        return origin == .codexLog ? Report(.codex, now: at(hours), log: reading)
                                   : Report(.codex, now: at(hours), live: reading)
    }
    private func tracked(_ reports: [Report], _ provider: Provider = .claude) -> RecentPace {
        var pace = RecentPace(provider)
        for r in reports { pace.update(r) }
        return pace
    }

    @Test func recentPaceIsComparedWithWhatTheRestOfTheWeekNeeds() throws {
        let fast = try #require(tracked([claude(40, 0), claude(41, 1), claude(43, 2)]).compare(claude(43, 2)).comparison)
        #expect(fast.from == at(0) && fast.to == at(2) && fast.hours == 2)
        #expect(fast.change == 3 && fast.rate == 1.5)
        #expect(close(fast.required, 57.0 / 98))
        #expect(fast.finish == 100 && fast.fastEnough)

        let slow = try #require(tracked([claude(40, 0), claude(41, 2)]).compare(claude(41, 2)).comparison)
        #expect(slow.rate == 0.5 && close(slow.required, 59.0 / 98))
        #expect(close(slow.finish, 90) && !slow.fastEnough)
    }

    @Test func redrawsAndRepeatedReadingsNeverAddSamples() {
        let first = claude(40, 0)
        var pace = RecentPace(.claude)
        for _ in 0..<5 { pace.update(first) }
        for minutes in stride(from: 1.0, through: 150, by: 7) { pace.update(claude(40, 0, age: minutes / 60)) }
        // The same observation rebuilt from scratch is still one observation.
        pace.update(Report(.claude, now: at(0.2), live: Reading(.claudeCLI, at(0), Meter("All models", 40, reset))))
        #expect(pace == tracked([first]))
        #expect(pace.samples[.claudeCLI]?.count == 1)
        #expect(pace.compare(claude(40, 0, age: 0.4)) == .unavailable(.collecting))
        #expect(pace.compare(claude(40, 0, age: 1.5)) == .unavailable(.stale))
    }

    @Test func unchangedRoundedReadingsGiveNoRateOrForecast() {
        let pace = tracked([claude(40, 0), claude(40, 1), claude(40, 2)])
        #expect(pace.compare(claude(40, 2)) == .unchanged(from: at(0), to: at(2), required: 60.0 / 98))
    }

    @Test func needsAtLeastAnHourWithinTheLastThreeHours() throws {
        var pace = tracked([claude(40, 0), claude(41, 0.75)])
        #expect(pace.compare(claude(41, 0.75)) == .unavailable(.collecting))
        pace.update(claude(42, 1))
        let hour = try #require(pace.compare(claude(42, 1)).comparison)
        #expect(hour.from == at(0) && hour.rate == 2)

        let edge = try #require(tracked([claude(40, 0), claude(43, 3)]).compare(claude(43, 3)).comparison)
        #expect(edge.hours == 3 && edge.rate == 1)
        let expired = tracked([claude(40, 0), claude(45, 3.5)])
        #expect(expired.samples[.claudeCLI]?.count == 1)
        #expect(expired.compare(claude(45, 3.5)) == .unavailable(.collecting))
        let later = try #require(tracked([claude(40, 0), claude(42, 2), claude(45, 3.5)]).compare(claude(45, 3.5)).comparison)
        #expect(later.from == at(2) && later.rate == 2)
    }

    @Test func staleFailedAndFutureReadingsAreNotCompared() {
        var pace = tracked([claude(40, 0), claude(42, 2)])
        #expect(pace.compare(claude(42, 2, age: 0.6)) == .unavailable(.stale))
        #expect(pace.compare(claude(42, 2, issue: .timeout)) == .unavailable(.stale))
        // A reading from after the report's own time is never trusted, even if a caller sets it directly.
        var ahead = claude(42, 2)
        ahead.reading = Reading(.claudeCLI, at(2.5), Meter("All models", 44, reset))
        ahead.weekly = ahead.reading?.weekly
        #expect(pace.compare(ahead) == .unavailable(.noWeek))
        pace.update(ahead)
        #expect(pace == tracked([claude(40, 0), claude(42, 2)]))
        // After the clock moves back, readings now in the future are dropped.
        pace.update(claude(40.5, 0.5))
        #expect(pace.samples[.claudeCLI]?.map(\.observed) == [at(0), at(0.5)])
        #expect(pace.compare(claude(40.5, 0.5)) == .unavailable(.collecting))
    }

    @Test func decreasingOrOutOfOrderReadingsNeverMakeAFakePace() throws {
        // Reaching 42 after a correction from 45 starts a new sequence.
        var pace = tracked([claude(40, 0), claude(45, 1)])
        #expect(pace.compare(claude(42, 2)) == .unavailable(.collecting))
        pace.update(claude(42, 2))
        #expect(pace.samples[.claudeCLI]?.map(\.meter.used) == [42])
        #expect(pace.compare(claude(42, 2)) == .unavailable(.collecting))

        pace = tracked([claude(40, 0), claude(38, 1.5)])
        #expect(pace.compare(claude(38, 1.5)) == .unavailable(.collecting))
        // An older reading, or a different one at the same time, is ignored by update and refused by compare.
        let older = Report(.claude, now: at(1.5), live: Reading(.claudeCLI, at(1.2), Meter("All models", 39, reset)))
        for stray in [older, claude(60, 1.5)] {
            pace.update(stray)
            #expect(pace.compare(stray) == .unavailable(.inconsistent))
        }
        #expect(pace == tracked([claude(40, 0), claude(38, 1.5)]))
        pace.update(claude(39, 2.5))
        let recovered = try #require(pace.compare(claude(39, 2.5)).comparison)
        #expect(recovered.from == at(1.5) && recovered.rate == 1)
    }

    @Test func aNewWeekMovedResetRenamedMeterOrOtherWindowStartsOver() throws {
        // The old week ends at hour 1. Its 95% is never compared with the new week's 1%.
        let old = at(1), next = at(169)
        var pace = tracked([claude(90, -1, reset: old), claude(95, 0.5, reset: old), claude(1, 1.5, reset: next)])
        #expect(pace.samples[.claudeCLI]?.count == 1)
        #expect(pace.compare(claude(1, 1.5, reset: next)) == .unavailable(.collecting))
        pace.update(claude(3, 2.5, reset: next))
        #expect(try #require(pace.compare(claude(3, 2.5, reset: next)).comparison).rate == 2)

        for changed in [claude(42, 2, reset: at(101)), claude(42, 2, name: "Current week")] {
            #expect(tracked([claude(40, 0), changed]).compare(changed) == .unavailable(.collecting))
        }
        // Only a seven-day meter is the week, even if a report carries another window there.
        let session = Report(.claude, now: at(2), live: Reading(.claudeCLI, at(2), Meter("All models", 42, at(4), seconds: 18000)))
        #expect(session.weekly != nil)
        #expect(tracked([claude(40, 0), session]).compare(session) == .unavailable(.noWeek))
    }

    @Test func sourcesAndProvidersAreNeverMixed() throws {
        // Codex alternates between the CLI and session logs. Each source is compared only with itself.
        var pace = tracked([codex(40, 0, .codexCLI), codex(41, 0.5, .codexLog), codex(42, 1.25, .codexCLI)], .codex)
        let cli = try #require(pace.compare(codex(42, 1.25, .codexCLI)).comparison)
        #expect(cli.from == at(0) && close(cli.rate, 1.6))
        #expect(pace.compare(codex(42, 1.25, .codexLog)) == .unavailable(.collecting))
        pace.update(codex(43, 1.5, .codexLog))
        let log = try #require(pace.compare(codex(43, 1.5, .codexLog)).comparison)
        #expect(log.from == at(0.5) && log.rate == 2)

        // Another provider's report, or a reading from another provider's source, is not this week.
        #expect(tracked([claude(40, 0), claude(42, 2)], .codex).samples.isEmpty)
        #expect(pace.compare(claude(42, 2)) == .unavailable(.noWeek))
        let mislabeled = Report(.claude, now: at(2), live: Reading(.codexCLI, at(2), Meter("All models", 42, reset)))
        #expect(tracked([claude(40, 0), mislabeled]).compare(mislabeled) == .unavailable(.noWeek))
    }

    @Test func fullOrBlockedPlansGetNoPaceAndOtherMetersAreIgnored() throws {
        #expect(tracked([claude(98, 0), claude(100, 2)]).compare(claude(100, 2)) == .unavailable(.full))
        let blocked = claude(42, 2, extras: [Meter("5-hour", 100, at(3), seconds: 18000)])
        #expect(blocked.blocked)
        #expect(tracked([claude(40, 0), blocked]).compare(blocked) == .unavailable(.blocked))
        // Extra meters come and go without touching the weekly series. A full model-only week doesn't block.
        let open = claude(42, 2, extras: [Meter("Mystery", 100, reset), Meter("Burst", 3, at(2.5), seconds: 5400)])
        #expect(!open.blocked && open.extras.count == 2)
        let pace = tracked([claude(40, 0, extras: [Meter("Fable", 7, reset)]), claude(41, 1), open])
        #expect(try #require(pace.compare(open).comparison).rate == 1)
        #expect(pace.compare(open) == pace.compare(claude(42, 2)))
    }

    @Test func tokenCountsNeverStandInForThePlanPercentage() {
        let busy = Ledger((0..<50).map { Request(.claude, at(Double($0) / 25), "x", Tokens(input: 1_000_000)) })
        let unmetered = Report(.claude, now: at(2), ledger: busy)
        var pace = tracked([claude(40, 0)])
        pace.update(unmetered)
        #expect(pace == tracked([claude(40, 0)]))
        #expect(pace.compare(unmetered) == .unavailable(.noWeek))
        let metered = Report(.claude, now: at(2), ledger: busy,
                             live: Reading(.claudeCLI, at(2), Meter("All models", 42, reset)))
        #expect(pace.compare(metered) == pace.compare(claude(42, 2)))
    }

    @Test func malformedOrHugeInputIsIgnoredAndMemoryStaysBounded() throws {
        let fine = tracked([claude(40, 0)])
        var nan = claude(41, 2)
        nan.weekly = Meter("All models", .nan, reset)
        var mismatched = claude(41, 2)
        mismatched.weekly = Meter("All models", 99, reset)
        let endless = Reading(.claudeCLI, Date(timeIntervalSinceReferenceDate: -.infinity), Meter("All models", 41, reset))
        for bad in [nan, mismatched, claude(1e308, 2), claude(-1, 2),
                    claude(41, 2, name: String(repeating: "x", count: 100_000)),
                    claude(41, 2, reset: Date(timeIntervalSinceReferenceDate: .infinity)),
                    Report(.claude, now: at(2), live: endless)] {
            var pace = fine
            pace.update(bad)
            #expect(pace == fine)
            #expect(pace.compare(bad) == .unavailable(.noWeek))
        }

        // Ten hours of session-log readings every 45 seconds, each drawn three times.
        var pace = RecentPace(.codex)
        var most = 0
        for step in 0...800 {
            let hours = Double(step) * 45 / 3600
            let reading = Reading(.codexLog, at(hours), Meter("Weekly", 10 + Double(step) / 100, reset))
            for redraw in 0..<3 {
                pace.update(Report(.codex, now: at(hours).addingTimeInterval(Double(redraw) * 10), log: reading))
            }
            most = max(most, pace.samples.values.map(\.count).reduce(0, +))
        }
        #expect(most <= 20)
        let last = Report(.codex, now: at(10), log: Reading(.codexLog, at(10), Meter("Weekly", 18, reset)))
        let recent = try #require(pace.compare(last).comparison)
        #expect(recent.hours >= 2.75 && recent.hours <= 3)
        #expect(close(recent.rate, 0.8))
    }
}
