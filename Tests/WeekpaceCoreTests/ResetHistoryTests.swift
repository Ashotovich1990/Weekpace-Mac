import Foundation
import Testing
@testable import WeekpaceCore

struct ResetHistoryTests {
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    func sample(_ used: Double, at hour: Double, due: Double, origin: Origin = .codexCLI,
                issue: LimitIssue? = nil, blocked: Bool = false) -> Report {
        let at = t.addingTimeInterval(hour * 3600)
        let meter = Meter("private name", used, t.addingTimeInterval(due * 3600))
        let extras = blocked ? [Meter("5h", 100, at.addingTimeInterval(10), seconds: 18000)] : []
        return Report(origin.provider, now: at, live: Reading(origin, at, meter, extras: extras), issue: issue)
    }

    @Test func twoEarlyDropsRemainVisibleAcrossRestart() throws {
        var h = ResetHistory()
        for r in [sample(83, at: 0, due: 28), sample(0, at: 9, due: 177), sample(22, at: 27, due: 177)] {
            h.update([r], now: r.now)
            h.update([r], now: r.now)
        }
        let early = sample(22, at: 27, due: 177)
        #expect(h.warning(early) == .previousEstimate)
        let data = try #require(h.data)
        #expect(!String(decoding: data, as: UTF8.self).contains("private name"))
        let newest = sample(1, at: 28.4, due: 196)
        h = ResetHistory(data: data, now: newest.now)
        h.update([newest], now: newest.now)
        #expect(h.changes(for: .codex, now: newest.now).map(\.before.used) == [22, 83])
        #expect(h.changes(for: .codex, now: newest.now).first?.before.reset == early.weekly?.reset)
        #expect(h.changes(for: .claude, now: newest.now).isEmpty)
        #expect(h.warning(newest) == nil)
        #expect(h.changes(for: .codex, now: t.addingTimeInterval(31 * 86400)).isEmpty)
    }

    @Test func rejectsNoiseAndUnrelatedWindows() {
        for other in [sample(0, at: 1, due: 25), sample(84, at: 1, due: 169),
                      sample(0, at: 25, due: 193), sample(0, at: 0, due: 165),
                      sample(2, at: 1, due: 165, origin: .codexLog), sample(1, at: 1, due: 168, issue: .timeout)] {
            var h = ResetHistory()
            h.update([sample(83, at: 0, due: 24)], now: t)
            h.update([other], now: other.now)
            #expect(h.changes(for: .codex, now: other.now).isEmpty)
        }
        #expect(ResetHistory(data: Data([1,2]), now: t).data == nil)
    }

    @Test func freshWarningOnlyWithUsefulCapacity() {
        let h = ResetHistory()
        #expect(h.warning(sample(75, at: 0, due: 24)) == .finalDay)
        #expect(h.warning(sample(76, at: 0, due: 24)) == nil)
        #expect(h.warning(sample(10, at: 0, due: 25)) == nil)
        #expect(h.warning(sample(10, at: 0, due: 20, issue: .timeout)) == nil)
        #expect(h.warning(sample(10, at: 0, due: 20, blocked: true)) == nil)
    }

    @Test func signOutForgetsComparison() {
        var h = ResetHistory()
        for r in [sample(92, at: 0, due: 20), sample(0, at: 1, due: 169),
                  sample(2, at: 2, due: 169, issue: .signedOut)] {
            h.update([r], now: r.now)
        }
        #expect(h.data == nil)
    }

    @Test func delayedLogScanUsesTheObservationTimeAcrossRestart() throws {
        var h = ResetHistory()
        let first = sample(83, at: 0, due: 24, origin: .codexLog)
        h.update([first], now: t)
        let data = try #require(h.data)
        let due = try #require(first.weekly?.reset)
        let scan = due.addingTimeInterval(60)
        for offset in [-1741, -1740, -60, 0, 30] {
            let observed = due.addingTimeInterval(TimeInterval(offset))
            let reading = Reading(.codexLog, observed, Meter("Weekly", 3, due.addingTimeInterval(600000)))
            let report = Report(.codex, now: scan, log: reading)
            var reopened = ResetHistory(data: data, now: scan)
            reopened.update([report], now: scan)
            let expected = (-1740..<0).contains(offset) ? 1 : 0
            #expect(reopened.changes(for: .codex, now: scan).count == expected)
            #expect(reopened.warning(report) == nil)
        }
        #expect(ResetHistory(data: data, now: due.addingTimeInterval(1800)).data == nil)
    }

    @Test func fivePointThresholdSurvivesFractionConversion() {
        // Gemini reports a remaining fraction. Converting 80% and 85% remaining
        // into used percentages can yield a difference just below five.
        for remaining in [0.85, 0.849999] {
            var h = ResetHistory()
            let first = sample((1 - 0.80) * 100, at: 0, due: 24, origin: .geminiCLI)
            let next = sample((1 - remaining) * 100, at: 1, due: 169, origin: .geminiCLI)
            h.update([first], now: first.now)
            h.update([next], now: next.now)
            let reopened = ResetHistory(data: h.data, now: next.now)
            #expect(reopened.changes(for: .gemini, now: next.now).count == (remaining == 0.85 ? 1 : 0))
        }
    }
}
