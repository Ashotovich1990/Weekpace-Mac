import Foundation
import Testing
import WeekpaceCore
@testable import WeekpaceUI

@MainActor
struct RememberTests {
    @Test func weekHistoryMustBeEnabledAndTurningItOffRemovesTheArchive() throws {
        let key = "local.weekpace.test.\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        let now = Date()
        let reset = now.addingTimeInterval(600)
        let check = Reading(.claudeCLI, now, Meter("All models", 61, reset),
                            extras: [Meter("Fable", 100, reset)])
        ui.accept(.success(check), for: .claude)
        #expect(!ui.keepWeeks)
        #expect(prefs.data(forKey: "weeklyChecks") == nil)
        #expect(ui.weekHistory.finished(.claude, now: reset).isEmpty)
        ui.keepWeeks = true
        #expect(prefs.data(forKey: "weeklyChecks") != nil)
        let restarted = Dashboard(preferences: prefs)
        #expect(restarted.keepWeeks)
        #expect(restarted.weekHistory.finished(.claude, now: reset).map(\.used) == [61, 100])
        restarted.accept(.failure(.timeout), for: .claude)
        #expect(restarted.weekHistory.finished(.claude, now: reset).count == 2)
        restarted.keepWeeks = false
        #expect(restarted.weekHistory.finished(.claude, now: reset).isEmpty)
        #expect(prefs.data(forKey: "weeklyChecks") == nil)
        #expect(prefs.data(forKey: "latest") != nil)
        let after = Dashboard(preferences: prefs)
        #expect(!after.keepWeeks)
        #expect(after.weekHistory.finished(.claude, now: reset).isEmpty)
    }

    @Test func enablingHistoryAfterSleepDoesNotArchiveAnOldReading() throws {
        let key = "local.weekpace.test.\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        let t = Date().addingTimeInterval(-3600)
        let reset = t.addingTimeInterval(1200)
        let reading = Reading(.claudeCLI, t, Meter("All models", 52, reset))
        ui.board = Board(now: t, data: nil, live: [.claude: reading])
        ui.keepWeeks = true
        #expect(ui.weekHistory == WeekHistory())
        #expect(prefs.object(forKey: "weeklyChecks") == nil)
    }

    @Test func oldRecordsArePrunedAtLaunchWithoutRefreshing() throws {
        let key = "local.weekpace.test.\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let t = Date().addingTimeInterval(-40 * 86400)
        var h = WeekHistory()
        let reading = Reading(.codexCLI, t, Meter("Weekly", 66, t.addingTimeInterval(600)))
        h.update([Report(.codex, now: t, live: reading)], now: t)
        prefs.set(true, forKey: "keepWeeks")
        let saved: Data = try #require(h.data)
        prefs.set(saved, forKey: "weeklyChecks")
        let ui = Dashboard(preferences: prefs)
        #expect(ui.keepWeeks)
        #expect(ui.weekHistory == WeekHistory())
        #expect(prefs.data(forKey: "weeklyChecks") == nil)
    }
}
