import Foundation
import Testing
import WeekpaceCore
@testable import WeekpaceUI

@MainActor
struct ResetPreferenceTests {
    @Test func previousEstimateIsOptInAndErasable() throws {
        let key = "local.weekpace.test.\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        let now = Date()
        let first = Reading(.codexCLI, now.addingTimeInterval(-180), Meter("Weekly", 83, now.addingTimeInterval(7200)))
        let last = Reading(.codexCLI, now.addingTimeInterval(-60), Meter("Weekly", 1, now.addingTimeInterval(600000)))
        ui.accept(.success(first), for: .codex)
        #expect(prefs.data(forKey: "weeklyResetChanges") == nil)
        ui.keepWeeks = true
        ui.accept(.success(last), for: .codex)
        let reopened = Dashboard(preferences: prefs)
        #expect(reopened.resetHistory.changes(for: .codex, now: now).count == 1)
        reopened.keepWeeks = false
        #expect(prefs.data(forKey: "weeklyResetChanges") == nil)
        #expect(reopened.resetHistory.data == nil)
    }

    @Test func lateSignOutClearsOnlyTheDeselectedProvider() throws {
        let key = "local.weekpace.test.\(UUID().uuidString)"
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        let now = Date()
        ui.keepWeeks = true
        for origin in [Origin.codexCLI, .geminiCLI] {
            let first = Reading(origin, now.addingTimeInterval(-180), Meter("Weekly", 85, now.addingTimeInterval(7200)))
            let second = Reading(origin, now.addingTimeInterval(-60), Meter("Weekly", 35, now.addingTimeInterval(90000)))
            ui.accept(.success(first), for: origin.provider)
            ui.accept(.success(second), for: origin.provider)
            #expect(ui.resetHistory.changes(for: origin.provider, now: now).count == 1)
        }
        ui.setProviders([.gemini])
        ui.accept(.failure(.signedOut), for: .codex)
        #expect(ui.board.providers == [.gemini])
        #expect(ui.resetHistory.changes(for: .codex, now: now).isEmpty)
        let saved = ResetHistory(data: prefs.data(forKey: "weeklyResetChanges"), now: now)
        #expect(saved == ui.resetHistory)
        let reopened = Dashboard(preferences: prefs)
        #expect(reopened.resetHistory.changes(for: .codex, now: now).isEmpty)
        #expect(reopened.resetHistory.changes(for: .gemini, now: now).count == 1)
        reopened.setProviders([.codex, .gemini])
        let last = try #require(reopened.board.reports.first { $0.provider == .codex })
        #expect(last.issue == .signedOut && last.stale)
        #expect(reopened.resetHistory.warning(last) == nil)
        // The first post-login sample may belong to a different account.
        let fresh = Reading(.codexCLI, now, Meter("Weekly", 1, now.addingTimeInterval(600000)))
        reopened.accept(.success(fresh), for: .codex)
        #expect(reopened.resetHistory.changes(for: .codex, now: now).isEmpty)
        #expect(reopened.resetHistory.changes(for: .gemini, now: now).count == 1)
    }
}
