import Testing
import Foundation
import WeekpaceCore
@testable import WeekpaceUI

@MainActor private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
    let key = "local.weekpace.selection." + UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: key))
    defer { preferences.removePersistentDomain(forName: key) }
    try body(preferences)
}

@Test @MainActor func firstLaunchWaitsForSelectionAndOnlyChosenToolsAreChecked() throws {
    try withSettings { prefs in
        let ui = Dashboard(preferences: prefs)
        ui.prepareForLaunch()
        #expect(ui.isSettingUp)
        #expect(ui.menuTitle.isEmpty)
        ui.refresh(manual: true)
        #expect(!ui.busy)
        ui.setProviders([])
        #expect(ui.isSettingUp)
        ui.setProviders([.gemini, .codex])
        #expect(!ui.isSettingUp)
        #expect(ui.board.providers == [.codex, .gemini])
        #expect(ui.menuTitle == "—  ·  —")
        ui.setProviders([])
        #expect(ui.board.providers == [.codex, .gemini])
        let restored = Dashboard(preferences: prefs)
        restored.prepareForLaunch()
        #expect(!restored.isSettingUp)
        #expect(restored.board.providers == [.codex, .gemini])
        #expect(QuickView.size(for: 2).height < QuickView.size(for: 3).height)
        #expect(QuickView.size(for: 1).height < QuickView.size(for: 2).height)
    }
}

@Test @MainActor func previousInstallRetainsSettingsAndHiddenReadingsStayOutOfTheMenu() throws {
    try withSettings { prefs in
        let now = Date()
        let meter = Meter("Weekly", 17, now.addingTimeInterval(88000))
        let saved = [Provider.codex: Reading(.codexCLI, now, meter), .gemini: Reading(.geminiCLI, now, meter)]
        prefs.set(try JSONEncoder().encode(saved), forKey: "latest")
        prefs.set(28, forKey: "days")
        prefs.set(false, forKey: "automatic")
        let ui = Dashboard(preferences: prefs)
        ui.prepareForLaunch()
        #expect(!ui.isSettingUp && ui.range == 28 && !ui.automatic)
        #expect(ui.board.providers == Provider.allCases)
        ui.setProviders([.codex])
        ui.accept(.success(Reading(.geminiCLI, now, Meter("Weekly", 88, meter.reset))), for: .gemini)
        #expect(ui.menuTitle == "17%")
        ui.setProviders([.codex, .gemini])
        #expect(ui.menuTitle == "17%  ·  17%")
        #expect(!ui.automatic)
    }
}

@Test func disabledToolsCannotAffectChartErrorsPriorityOrManualChecks() throws {
    let now = Date()
    var scan = ScanResult()
    scan.errors = [.gemini]
    scan.missing = [.claude]
    scan.ledger = Ledger([Request(.codex, now, "a", Tokens(output: 8)),
                          Request(.claude, now, "b", Tokens(output: 44))])
    let high = Reading(.claudeCLI, now, Meter("All", 1, now.addingTimeInterval(80000)))
    let board = Board(now: now, data: scan, live: [.claude: high], selected: [.codex])
    #expect(board.reports.count == 1)
    #expect(board.priority == nil)
    #expect(board.errors.isEmpty && board.missing.isEmpty)
    let today = try #require(board.history.last)
    #expect(Metric.total.count(today, focus: nil) == 8)
    let plan = RefreshPlan(now: now, visible: true, automatic: true, manual: true,
                           lastScan: nil, attempts: [:], readings: [:], selected: [.gemini])
    #expect(plan.clients == [.gemini])
}
@Test @MainActor func selectingAProviderDoesNotEnableAutomaticLimitChecks() throws {
    try withSettings { prefs in
        let ui = Dashboard(preferences: prefs)
        ui.prepareForLaunch()
        ui.automatic = false
        ui.setProviders([.claude])
        ui.setProviders([.claude, .gemini])
        let after = Dashboard(preferences: prefs)
        after.prepareForLaunch()
        #expect(!after.isSettingUp && !after.automatic)
        #expect(after.board.providers == [.claude, .gemini])
        let plan = RefreshPlan(now: Date(), visible: true, automatic: after.automatic, manual: false,
                               lastScan: nil, attempts: [:], readings: [:], selected: after.selected)
        #expect(plan.scan && plan.clients.isEmpty)
    }
}

@Test func meterExplanationsDoNotClaimResetsOrDisplayIdenticalRoundedValues() throws {
    let time = Date()
    let end = time.addingTimeInterval(46000)
    func board(_ value: Double, _ delay: Double, previous: Board? = nil) -> Board {
        let t = time.addingTimeInterval(delay)
        let data = Reading(.codexCLI, t, Meter("Weekly", value, end))
        return Board(now: t, data: nil, live: [.codex: data], recent: previous?.recent ?? [:])
    }
    let initial = board(64, 0)
    let lower = board(12, 100, previous: initial)
    let report = try #require(lower.reports.first)
    let change = try #require(lower.change(for: report))
    let words = Display.changeDetail(change, provider: report.provider)
    #expect(words.contains("64%") && words.contains("12%"))
    #expect(words.contains("stayed the same"))
    let noise = board(11.9999, 200, previous: lower)
    let latest = try #require(noise.reports.first)
    #expect(noise.change(for: latest) == nil)
}
