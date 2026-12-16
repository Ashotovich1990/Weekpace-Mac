import Foundation
import Testing
@testable import WeekpaceCore

struct PaceWindowTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(_ used: Double? = 40, fable: Double = 72, session: Double = 8,
                        age: TimeInterval = 0, hours: Double = 28) -> Report {
        let end = now.addingTimeInterval(hours * 3600)
        let extras = [Meter("5-hour", session, now.addingTimeInterval(10800), seconds: 18000),
                      Meter("Fable", fable, end)]
        let reading = Reading(.claudeCLI, now.addingTimeInterval(-age),
                              used.map { Meter("All models", $0, end) }, extras: extras)
        return Report(.claude, now: now, live: reading)
    }

    @Test func narrowerWeekHasItsOwnPace() throws {
        let r = report()
        let windows = PaceWindow.all(in: r)
        let fable = try #require(windows.last)
        #expect(windows.map(\.meter.name) == ["5-hour", "Fable"])
        #expect(fable.shared && !fable.short)
        #expect(fable.timeLeft == 100800)
        #expect(fable.remaining == 28)
        #expect(r.pace?.remaining == 60)
        guard case .target(let goal, false) = fable.advice else {
            Issue.record("Expected a 24-hour target")
            return
        }
        #expect(abs(goal - 96) < 0.001)
        let day = try #require(PaceWindow.all(in: report(hours: 24)).last)
        #expect(day.advice == .target(100, byReset: true))
    }

    @Test func shortWindowsShowHeadroomWithoutADailyGoal() throws {
        let session = try #require(PaceWindow.all(in: report()).first)
        #expect(session.short && !session.shared)
        #expect(session.remaining == 92)
        #expect(session.advice == .noTarget)
        #expect(session.timeLeft == 10800)
        let codex = Report(.codex, now: now, live: Reading(.codexCLI, now, nil, extras: [session.meter]))
        #expect(PaceWindow.all(in: codex).first?.advice == .noTarget)
    }

    @Test func reachingOneModelLimitLeavesOtherModelsAvailable() throws {
        let reached = report(fable: 100)
        let window = try #require(PaceWindow.all(in: reached).last)
        #expect(window.advice == .reached(othersOpen: true))
        #expect(!reached.blocked)
        #expect(Report.priority([reached]) == .claude)
        for r in [report(100, fable: 100), report(fable: 100, session: 100),
                  report(fable: 100, age: 1801), report(nil, fable: 100)] {
            #expect(PaceWindow.all(in: r).last?.advice == .reached(othersOpen: false))
        }
    }

    @Test func suppressTargetsWhenBlockedOrOutdated() {
        for r in [report(100), report(session: 100), report(age: 1801)] {
            #expect(PaceWindow.all(in: r).last?.advice == .noTarget)
        }
        #expect(PaceWindow.all(in: report(nil)).last?.shared == false)
        #expect(PaceWindow.all(in: report(hours: -1)).count == 1)
        #expect(PaceWindow.all(in: report(fable: 101)).count == 1)
    }
}
