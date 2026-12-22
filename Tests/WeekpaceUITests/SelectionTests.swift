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
        ui.menuBar = .numbers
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
        // An install that never changed the menu bar setting moves to bars.
        #expect(ui.menuBar == .bars)
        ui.setProviders([.codex])
        ui.accept(.success(Reading(.geminiCLI, now, Meter("Weekly", 88, meter.reset))), for: .gemini)
        #expect(ui.menuBarBars?.rows.map(\.provider) == [.codex])
        ui.menuBar = .numbers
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

@Test @MainActor func relaunchRetriesAMissingClaudeWeekOnlyWhenAutomaticChecksAreOn() throws {
    try withSettings { prefs in
        let now = Date()
        let reset = now.addingTimeInterval(86400)
        let saved = Dashboard(preferences: prefs)
        saved.setProviders([.claude, .codex])
        saved.accept(.success(Reading(.codexCLI, now, Meter("Weekly", 48, reset))), for: .codex)
        saved.accept(.success(Reading(.claudeCLI, now, nil, extras: [Meter("Fable", 0, reset)])), for: .claude)

        let reopened = Dashboard(preferences: prefs)
        let check = now.addingTimeInterval(30)
        #expect(reopened.refreshPlan(now: check, visible: true, manual: false).clients == [.claude])
        reopened.automatic = false
        #expect(reopened.refreshPlan(now: check, visible: true, manual: false).clients.isEmpty)

        reopened.automatic = true
        reopened.accept(.success(Reading(.claudeCLI, now, Meter("All models", 5, reset))), for: .claude)
        let restored = Dashboard(preferences: prefs)
        #expect(restored.refreshPlan(now: check, visible: true, manual: false).clients.isEmpty)
        let bar = try #require(restored.menuBarBars?.rows.first { $0.provider == .claude })
        #expect(bar.fill != nil && bar.tick != nil)
    }
}

@Test @MainActor func signedOutMetersRemainHistoricalAcrossRelaunchAndFailedRetries() throws {
    try withSettings { prefs in
        let now = Date()
        let live = Reading(.claudeCLI, now.addingTimeInterval(-60),
                           Meter("All models", 20, now.addingTimeInterval(10000)))
        let second = Reading(.codexCLI, now.addingTimeInterval(-60),
                             Meter("Weekly", 90, now.addingTimeInterval(300000)))
        let first = Dashboard(preferences: prefs)
        first.setProviders([.claude, .codex])
        first.accept(.success(live), for: .claude)
        first.accept(.success(second), for: .codex)
        #expect(first.board.priority == .claude)
        first.accept(.failure(.signedOut), for: .claude)
        #expect(first.board.priority == .codex)
        let again = Dashboard(preferences: prefs)
        #expect(again.board.priority == .codex)
        let old = try #require(again.board.reports.first(where: { $0.provider == .claude }))
        #expect(old.issue == .signedOut && old.stale && old.weekly?.used == 20)
        again.accept(.failure(.timeout), for: .claude)
        #expect(again.board.reports.last?.issue == .signedOut)
        again.setProviders([.codex])
        again.setProviders([.codex, .claude])
        #expect(Dashboard(preferences: prefs).board.priority == .codex)
        let restored = Reading(.claudeCLI, now, Meter("All models", 10, now.addingTimeInterval(10000)))
        again.accept(.success(restored), for: .claude)
        #expect(again.board.priority == .claude)
        let recovered = try #require(again.board.reports.last)
        #expect(again.board.change(for: recovered) == nil)
        #expect(Dashboard(preferences: prefs).board.priority == .claude)
    }
}

@Test @MainActor func aRecentCodexSessionCannotRestartRecommendationsWhileSignedOut() throws {
    let now = Date()
    var scan = ScanResult()
    scan.codexLimit = Reading(.codexLog, now.addingTimeInterval(-60), Meter("Weekly", 25, now.addingTimeInterval(36000)))
    let live = Reading(.claudeCLI, now.addingTimeInterval(-60), Meter("All models", 50, now.addingTimeInterval(300000)))
    let board = Board(now: now, data: scan, live: [.claude: live], issues: [.codex: .signedOut],
                      selected: [.codex, .claude])
    #expect(board.priority == .claude)
    #expect(board.menuTitle.hasPrefix("~25%"))
    #expect(board.comparison(.codex) == .unavailable(.stale))
}

@Test @MainActor func onlyAWorkingCheckForTheSameAccountTypeCanRestorePlanStatus() throws {
    try withSettings { prefs in
        let now = Date()
        let full = Meter("Weekly", 100, now.addingTimeInterval(36000))
        let codex = Reading(.codexCLI, now, full)
        let claude = Reading(.claudeCLI, now, full)
        let ui = Dashboard(preferences: prefs)
        ui.setProviders([.codex, .claude])
        ui.accept(.success(codex), for: .codex)
        ui.accept(.success(claude), for: .claude)
        #expect(ui.board.allWeeklyLimitsReached)
        ui.accept(.failure(.signedOut), for: .codex)
        #expect(!ui.board.allWeeklyLimitsReached)
        ui.accept(.failure(.signedOut), for: .claude)
        ui.accept(.success(claude), for: .codex)
        ui.accept(.success(Reading(.codexLog, now, full)), for: .codex)
        ui.accept(.success(claude), for: .claude)
        let reopened = Dashboard(preferences: prefs)
        #expect(reopened.board.reports.first(where: { $0.provider == .codex })?.issue == .signedOut)
        #expect(reopened.board.reports.first(where: { $0.provider == .claude })?.issue == nil)
        #expect(!reopened.board.allWeeklyLimitsReached)
        reopened.accept(.success(codex), for: .codex)
        #expect(reopened.board.allWeeklyLimitsReached)
        #expect(prefs.object(forKey: "signedOutProviders") == nil)
    }
}
