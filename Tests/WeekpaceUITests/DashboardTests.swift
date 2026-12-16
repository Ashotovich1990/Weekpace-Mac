import SwiftUI
import WeekpaceCore
import Testing
@testable import WeekpaceUI

private let current = Date(timeIntervalSince1970: 1797109200)
func boardForPreview() -> Board {
    let codex = Reading(.codexCLI, current, Meter("Weekly", 1, Date(timeIntervalSince1970: 1797627600)))
    let claude = Reading(.claudeCLI, current, Meter("All models", 43, Date(timeIntervalSince1970: 1797195600)),
                         extras: [Meter("Fable", 76, Date(timeIntervalSince1970: 1797195600))])
    let gemini = Reading(.geminiCLI, current, Meter("Weekly", 0.125, current.addingTimeInterval(580000)),
                         extras: [Meter("5-hour", 0.5, current.addingTimeInterval(15300), seconds: 18000)])
    var data = ScanResult()
    let entries: [Request] = (0..<28).flatMap { i -> [Request] in
        let time = current.addingTimeInterval(Double(-i) * 86400)
        let volumes = [0,83,46,152,120,37,22]
        let folders: [String?] = ["Atlas", "Atlas", "Build tools", "Atlas", "Reports", nil, "Reports"]
        return [Request(.codex, time, "gpt-sample", Tokens(input: 120000, reads: 1550030 * (i%4+1), output: 41350), folder: folders[i%7]),
                Request(.claude, time, "claude-sample", Tokens(input: 1500, writes: 216730, reads: volumes[i%7] * 1000000, output: 730498), folder: folders[i%7]),
                Request(.gemini, time, "Gemini 4 Hydrogen (High)", Tokens(input: 503182, reads: (i%3 + 1) * 1708412, output: 81152), folder: "Reports")]
    }
    data.ledger = Ledger(entries)
    return Board(now: current, data: data, live: [.codex: codex, .claude: claude, .gemini: gemini])
}
@Test func menuReflectsUsedPercentAndNeverZerosMissingData() {
    let board = boardForPreview()
    #expect(board.menuTitle.contains("1%"))
    #expect(board.menuTitle.contains("43%"))
    #expect(board.priority == .claude)
    let offline = Board(now: current, data: ScanResult(), live: [:])
    #expect(offline.menuTitle.contains("—"))
    #expect(offline.priority == nil)
    #expect(offline.loaded)
}
@Test @MainActor func changingRangeAndSettingsIsPersistentAndDoesNotChangeCycles() throws {
    let key = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: key))
    defer { preferences.removePersistentDomain(forName: key) }
    let ui = Dashboard(preferences: preferences)
    ui.board = boardForPreview()
    #expect(ui.chartDays.count == 7)
    let tokens = ui.board.reports.map(\.tokens)
    ui.range = 28
    ui.metric = .fresh
    #expect(ui.chartDays.count == 28)
    #expect(ui.board.reports.map(\.tokens) == tokens)
    ui.showNumbers = false
    ui.automatic = false
    #expect(ui.menuTitle.isEmpty)
    let restored = Dashboard(preferences: preferences)
    #expect(restored.metric == .fresh)
    #expect(restored.range == 28)
    #expect(!restored.automatic && !restored.showNumbers)
}
@Test func formattingProtectsSmallValuesAndTimeAtBoundaries() {
    #expect(Display.number(0) == "0")
    #expect(Display.number(459_460_000) == 459.5.formatted() + "M")
    #expect(Display.number(1_452_000_000) == 1.45.formatted() + "B")
    #expect(Display.number(999_999) == "1M")
    #expect(Display.percent(0.01) == "<1%")
    #expect(Display.percent(99.99) != "100%")
    #expect(Display.left(10) == "<1m")
    #expect(Display.left(86400 + 7200) == "1d 2h")
    #expect(Display.left(3650) == "1h")
}

@Test func refreshPlanDistinguishesManualScheduledAndNewWindows() {
    let recent = current.addingTimeInterval(-150)
    let expired = Reading(.claudeCLI, recent, Meter("All", 100, current.addingTimeInterval(-10)))
    let schedule = RefreshPlan(now: current, visible: true, automatic: true, manual: false, lastScan: recent,
                               attempts: [.codex: recent, .claude: recent], readings: [.claude: expired])
    #expect(schedule.clients == [.claude, .gemini])
    #expect(schedule.scan)
    let offline = RefreshPlan(now: current, visible: true, automatic: false, manual: false, lastScan: nil,
                              attempts: [:], readings: [:])
    #expect(offline.scan)
    #expect(offline.clients.isEmpty)
    let manual = RefreshPlan(now: current, visible: false, automatic: false, manual: true, lastScan: current,
                             attempts: [.codex: recent], readings: [:])
    #expect(manual.scan)
    #expect(manual.clients == [.codex, .claude, .gemini])
}
@Test @MainActor func lastGoodLimitsSurviveFailureAndAppRelaunch() throws {
    let key = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: key))
    defer { preferences.removePersistentDomain(forName: key) }
    let live = Reading(.claudeCLI, Date(), Meter("All", 71, Date().addingTimeInterval(72000)))
    let ui = Dashboard(preferences: preferences)
    ui.accept(.success(live), for: .claude)
    ui.accept(.failure(.timeout), for: .claude)
    #expect(ui.board.reports.first(where: { $0.provider == .claude })?.weekly?.used == 71)
    #expect(ui.board.reports.first(where: { $0.provider == .claude })?.stale == true)
    #expect(ui.board.reports.first(where: { $0.provider == .claude })?.issue == .timeout)
    let next = Dashboard(preferences: preferences)
    #expect(next.board.reports.first(where: { $0.provider == .claude })?.weekly?.used == 71)
}

@Test func unattendedRefreshCadenceDependsOnWindowVisibility() {
    func wantsCheck(after seconds: Double, open: Bool) -> Set<Provider> {
        RefreshPlan(now: current.addingTimeInterval(seconds), visible: open, automatic: true, manual: false,
                    lastScan: current, attempts: [.codex: current, .claude: current, .gemini: current], readings: [:]).clients
    }
    #expect(wantsCheck(after: 899, open: true).isEmpty)
    #expect(wantsCheck(after: 900, open: true) == [.codex, .claude, .gemini])
    #expect(wantsCheck(after: 1799, open: false).isEmpty)
    #expect(wantsCheck(after: 1800, open: false) == [.codex, .claude, .gemini])
}
@Test func geminiMenuAndChartAreAccurateEvenForSmallUsage() throws {
    let board = boardForPreview()
    #expect(board.reports.map(\.provider) == [.codex, .claude, .gemini])
    #expect(board.menuTitle.components(separatedBy: "  ·  ") == ["1%", "43%", 0.12.formatted() + "%"])
    let day = try #require(board.history.last)
    #expect(day[.gemini].output == 81152)
    #expect(Display.percent(0.005, for: .gemini) != "0%")
    #expect(Display.percent(99.995, for: .gemini) != "100%")
    let nearlyFull = Reading(.geminiCLI, current, Meter("Weekly", 99.998, current.addingTimeInterval(100000)))
    let report = Report(.gemini, now: current, live: nearlyFull)
    #expect(Display.target(report, compact: true).hasPrefix(">" + 99.99.formatted() + "%"))
    #expect(Metric.total.count(day, focus: .gemini) == day.gemini.total)
    #expect(Metric.fresh.count(day, focus: .gemini) == 503182 + 81152)
    #expect(Metric.output.count(day, focus: nil) == 41350 + 730498 + 81152)
}

@Test @MainActor func geminiKeepsLastGoodReadingAndDoesNotReplacePreviousPlans() throws {
    let key = UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: key))
    defer { prefs.removePersistentDomain(forName: key) }
    let now = Date()
    let week = Meter("Weekly", 31, now.addingTimeInterval(120000))
    let previous: [Provider: Reading] = [.codex: Reading(.codexCLI, now, week), .claude: Reading(.claudeCLI, now, week)]
    prefs.set(try JSONEncoder().encode(previous), forKey: "latest")
    let ui = Dashboard(preferences: prefs)
    #expect(ui.board.reports.map(\.weekly?.used) == [31,31,nil])
    ui.accept(.success(Reading(.geminiCLI, now, Meter("Weekly", 26, week.reset))), for: .gemini)
    ui.accept(.failure(.unexpected), for: .gemini)
    #expect(ui.board.reports.last?.stale == true)
    #expect(ui.board.reports.last?.weekly?.used == 26)
    #expect(ui.board.menuTitle.hasSuffix("~26%"))
    let next = Dashboard(preferences: prefs)
    #expect(next.board.reports.map(\.weekly?.used) == [31,31,26])
}

@Test func geminiRefreshesAfterTheShortLimitExpires() {
    let recent = current.addingTimeInterval(-60)
    let gemini = Reading(.geminiCLI, recent, Meter("Weekly", 44, current.addingTimeInterval(86000)),
                         extras: [Meter("5-hour", 100, current.addingTimeInterval(-1), seconds: 18000)])
    let plan = RefreshPlan(now: current, visible: true, automatic: true, manual: false, lastScan: recent,
                           attempts: [.codex: recent, .claude: recent, .gemini: recent], readings: [.gemini: gemini])
    #expect(plan.clients == [.gemini])
}
