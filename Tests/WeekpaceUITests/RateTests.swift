import Foundation
import Testing
import WeekpaceCore
@testable import WeekpaceUI

@Test func usefulRateFormatting() {
    let oneDecimal = 1.7.formatted(.number.precision(.fractionLength(1)))
    #expect(Display.rate(1.692) == oneDecimal + " pts/h")
    #expect(Display.rate(1) == "1 pt/h")
    #expect(Display.rate(0.002).hasPrefix("<"))
    #expect(Display.rate(.infinity) == "—")
    #expect(Display.rate(-1) == "—")
    #expect(Display.rate(1e15).hasPrefix(">"))
}

@Test func hourlyTargetUsesTheAccountAndHonorsSessionLimits() throws {
    let now = Date(timeIntervalSince1970: 1_793_400_000)
    let reset = now.addingTimeInterval(23.5 * 3600)
    func account(_ amount: Double, extras: [Meter] = [], age: Double = 0) -> Report {
        Report(.claude, now: now, live: Reading(.claudeCLI, now.addingTimeInterval(-age),
                                                Meter("All", amount, reset), extras: extras))
    }
    let r = account(60, extras: [Meter("Fable", 100, reset)])
    #expect(abs((try #require(r.hourlyTarget)) - 40 / 23.5) < 0.00001)
    #expect(account(60, extras: [Meter("Session", 100, now.addingTimeInterval(45), seconds: 18000)]).hourlyTarget == nil)
    #expect(account(60, age: 1801).hourlyTarget == nil)
    #expect(account(100).hourlyTarget == nil)
    #expect(Report(.codex, now: now).hourlyTarget == nil)
    #expect(Report.priority([account(60), account(100)]) == .claude)
}

@Test func finalDayUsesTheRequiredHourlyRate() throws {
    let now = Date(timeIntervalSince1970: 1_793_400_000)
    let short = Meter("Session", 100, now.addingTimeInterval(250), seconds: 18_000)
    func report(_ hours: Double = 24, _ extra: [Meter] = [], _ amount: Double = 52, _ age: Double = 0) -> Report {
        let end = now.addingTimeInterval(3600 * hours)
        return Report(.claude, now: now, live: Reading(.claudeCLI, now.addingTimeInterval(-age),
                                                       Meter("All models", amount, end), extras: extra))
    }
    #expect(Display.target(report()) == "100% · 2 pts/h")
    #expect(Display.target(report(48)) == "76% used (+24 pts)")
    #expect(Display.target(report(48), compact: true) == "76% (+24 pts)")
    #expect(Display.target(report(24, [short])) == "Target paused")
    #expect(Display.target(report(48, [short])) == "Target paused")
    #expect(Display.target(report(24, [], 100)) == "Reached")
    #expect(Display.target(report(24, [], 50, 1801)) == "Refresh for target")
    #expect(Display.target(Report(.claude, now: now)) == "Refresh for target")
}

private let anchor = Date(timeIntervalSince1970: 1_793_400_000)
func pacePreview(_ points: Double, minutes: Int, previous: Board? = nil) -> Board {
    let now = anchor.addingTimeInterval(Double(minutes * 60))
    let reset = anchor.addingTimeInterval(24 * 3600)
    let r = Reading(.claudeCLI, now, Meter("All models", points, reset),
                    extras: [Meter("Fable", 100, reset)])
    return Board(now: now, data: ScanResult(), live: [.claude:r], recent: previous?.recent ?? [:])
}

@Test func currentPushUsesRealObservationsAndCanReachTheCap() throws {
    let first = pacePreview(57, minutes: 0)
    let repeated = pacePreview(57, minutes: 0, previous: first)
    let early = pacePreview(58, minutes: 29, previous: repeated)
    #expect(early.comparison(.claude) == .unavailable(.collecting))
    let latest = pacePreview(60, minutes: 81, previous: early)
    guard case let .measured(p) = latest.comparison(.claude) else {
        Issue.record("Expected a recent pace after 81 minutes")
        return
    }
    #expect(p.change == 3)
    #expect(abs(p.rate - 3 / 1.35) < 0.00001)
    #expect(abs(p.required - 40 / (24 - 1.35)) < 0.00001)
    #expect(p.fastEnough)
    #expect(p.finish == 100)
    #expect(latest.comparison(.codex) == .unavailable(.noWeek))
}

@Test func aDecreaseStartsNewHistoryWithoutMixingIntervals() {
    let first = pacePreview(20, minutes: 0)
    let high = pacePreview(36, minutes: 30, previous: first)
    let lower = pacePreview(29, minutes: 75, previous: high)
    #expect(lower.comparison(.claude) == .unavailable(.collecting))
    let next = pacePreview(30, minutes: 136, previous: lower)
    guard case let .measured(p) = next.comparison(.claude) else {
        Issue.record("A clean hour after the drop should count")
        return
    }
    #expect(p.change == 1)
    #expect(p.fastEnough == false)
    #expect(p.finish < 100 && p.finish > 30)
}

@Test @MainActor func onlyTheLatestReadingSurvivesRelaunch() throws {
    let key = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: key))
    defer { preferences.removePersistentDomain(forName: key) }
    let now = Date()
    let reset = now.addingTimeInterval(20 * 3600)
    let before = Reading(.claudeCLI, now.addingTimeInterval(-5400), Meter("All models", 56, reset))
    let current = Reading(.claudeCLI, now, Meter("All models", 59, reset))
    preferences.set(try JSONEncoder().encode([Provider.claude:before]), forKey: "latest")
    let ui = Dashboard(preferences: preferences)
    ui.accept(.success(current), for: .claude)
    guard case let .measured(value) = ui.board.comparison(.claude) else {
        Issue.record("A fresh check can use the last saved observation")
        return
    }
    #expect(abs(value.rate - 2) < 0.001)
    ui.accept(.failure(.timeout), for: .claude)
    #expect(ui.board.comparison(.claude) == .unavailable(.stale))
    let restarted = Dashboard(preferences: preferences)
    #expect(restarted.board.comparison(.claude) == .unavailable(.collecting))
    let data = try #require(preferences.data(forKey: "latest"))
    let readings = try JSONDecoder().decode([Provider: Reading].self, from: data)
    #expect(readings[.claude]?.weekly?.used == 59)
    #expect(preferences.persistentDomain(forName: key)?.keys.sorted() == ["latest"])
}

@Test func sessionSummaryShowsRemainingAndOwnResetWithoutRoundingToZero() {
    let now = Date(timeIntervalSince1970: 1_793_400_000)
    let reset = now.addingTimeInterval(7200)
    func report(_ used: Double) -> Report {
        Report(.gemini, now: now, live: Reading(.geminiCLI, now,
            Meter("Weekly", 59.8, now.addingTimeInterval(250000)),
            extras: [Meter("5-hour", used, reset, seconds: 18000)]))
    }
    let near = Display.limitSummary(report(99.4545))
    #expect(near.contains("weekly"))
    #expect(near.contains("5h"))
    #expect(near.contains(0.55.formatted() + "% left"))
    #expect(near.contains(Display.time(reset)))
    #expect(!near.contains("reached"))
    #expect(Display.limitSummary(report(100)).contains("5h limit reached"))
}
