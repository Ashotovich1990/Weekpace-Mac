import Testing
import Foundation
@testable import WeekpaceCore

@Test func terminalAppliesIncrementalDigitReplacementsAndAbsoluteCursorMoves() throws {
    let first = "\u{1b}[2J\u{1b}[H\r\u{1b}[2C\u{1b}[4BCurrent week (all models)\r\u{1b}[1B\u{1b}[54G42% used\r\u{1b}[1BResets\u{1b}[9GDec\u{1b}[13G13\u{1b}[16Gat\u{1b}[19G5pm (America/Los_Angeles)"
    let patch = "\u{1b}[H\r\u{1b}[5B\u{1b}[55G3\u{1b}[60;1H"
    let screen = TerminalScreen.render(Data((first + patch).utf8))
    #expect(screen.contains("43% used"))
    #expect(!screen.contains("42% used"))
    #expect(Claude.parse(screen, now: now)?.weekly?.used == 43)
}
@Test func terminalClearsOldRowsAndIgnoresTitleAndColorEscapes() {
    let output = "\u{1b}]0;title\u{7}discarded\r\u{1b}[2K\u{1b}[32mdone\u{1b}[0m"
    let screen = TerminalScreen.render(Data(output.utf8))
    #expect(screen.trimmingCharacters(in: .whitespacesAndNewlines) == "done")
}
@Test func claudeSeparatesOverallSessionAndModelSpecificWindows() throws {
    let text = """
        Current session
        ▌ 8% used
        Resets 4:00pm (America/Los_Angeles)
        Current week (all models)
        █████ 43% used
        Resets Dec 13 at 5pm (America/Los_Angeles) · day 6 of 7
        Current week (Fable)
        ██████████ 76% used
        Resets Dec 13 at 5pm (America/Los_Angeles)
        What's contributing to your usage?
        100% Save max effort for hard tasks
        """
    let value = try #require(Claude.parse(text, now: now))
    #expect(value.weekly?.used == 43)
    #expect(value.weekly?.reset == end)
    #expect(value.extras.map(\.used) == [8,76])
    #expect(value.extras.first?.reset == instant("2026-12-13T00:00:00Z"))
    #expect(value.extras.last?.name == "Fable")
    #expect(value.origin == .claudeCLI)
}
@Test func claudeUsageBoostKeepsTheReportedWeekSeparateFromModelLimits() throws {
    let panel = """
        Current week (all models) · Up to 2x
        ██     ┃                                           4% used
        Resets Dec 13 at 5pm (America/Los_Angeles) · day 6 of 7
        Current week (Fable)
        ┃                                           0% used
        Resets Dec 13 at 5pm (America/Los_Angeles)
        """
    let reading = try #require(Claude.parse(panel, now: now))
    #expect(reading.weekly == Meter("All models", 4, end))
    #expect(reading.extras == [Meter("Fable", 0, end)])
}

@Test func claudeUsageBoostDoesNotTurnAModelOrSessionIntoAnAccountWeek() throws {
    let panel = """
        Current session · Up to 2x
        100% used
        Resets 4pm (America/Los_Angeles)
        Current week (Opus) · Up to 2x
        32% used
        Resets Dec 13 at 5pm (America/Los_Angeles)
        """
    let reading = try #require(Claude.parse(panel, now: now))
    #expect(reading.weekly == nil)
    #expect(reading.extras.map(\.name) == ["5-hour", "Opus"])
    #expect(Report(.claude, now: now, live: reading).blocked)
}

@Test func claudeSupportsWeekdaysAndDecemberRollover() {
    let day = "Current week (all models)\n██ 31.5% used\nResets Sunday at 5:00 PM (America/Los_Angeles)"
    #expect(Claude.parse(day, now: now)?.weekly?.reset == end)
    #expect(Claude.parse(day, now: now)?.weekly?.used == 31.5)
    let year = "Current week\n██ 70% used\nResets Jan 2, 13:30 (UTC)"
    #expect(Claude.parse(year, now: instant("2026-12-31T02:00:00Z"))?.weekly?.reset == instant("2027-01-02T13:30:00Z"))
}
/// Claude Code adds the year when the next reset falls in a different one.
@Test func claudeReadsAResetDateThatIncludesTheYear() throws {
    let afterReset = instant("2026-12-28T01:23:00Z")
    let nextWeek = instant("2027-01-04T01:00:00Z")
    let panel = """
        Current week (all models) · Up to 2x
        0% used
        Resets Jan 3, 2027 at 5pm (America/Los_Angeles)
        Up to 2x usage until Jan 3, 4pm PT · Terms apply: clau.de/2x-terms
        Current week (Fable)
        0% used
        Resets Jan 3, 2027 at 5pm (America/Los_Angeles)
        """
    let reading = try #require(Claude.parse(panel, now: afterReset))
    #expect(reading.weekly == Meter("All models", 0, nextWeek))
    #expect(reading.extras == [Meter("Fable", 0, nextWeek)])
    for label in ["Jan 3 2027 at 5pm", "Jan 3, 2027, 5:00 PM", "Jan 3, 2027 17:00"] {
        let screen = "Current week\n4% used\nResets \(label) (America/Los_Angeles)"
        #expect(Claude.parse(screen, now: afterReset)?.weekly?.reset == nextWeek)
    }
    // A date in another year is not the next reset, even when its month and day match.
    #expect(Claude.parse(panel.replacingOccurrences(of: "2027", with: "2028"), now: afterReset) == nil)
}
@Test func neverInventAnOverallLimitOrAcceptStaleAndUnfinishedPanels() {
    let model = "Current week (Opus)\n76% used\nResets Dec 13 at 5pm (America/Los_Angeles)"
    #expect(Claude.parse(model, now: now)?.weekly == nil)
    #expect(Claude.parse(model, now: now)?.extras.first?.used == 76)
    let all = model.replacingOccurrences(of: "Opus", with: "all models")
    #expect(Claude.parse(all + "\nRefreshing usage…", now: now) == nil)
    #expect(Claude.parse(all, now: instant("2026-12-14T02:00:00Z")) == nil)
    #expect(Claude.parse("Current week\n0% used\nResets soon", now: now) == nil)
    #expect(Claude.parse("Current week (all models)\n\n" + model, now: now)?.weekly == nil)
}
@Test func onlySubmitWhenBuiltinUsageCommandIsSelected() {
    #expect(Claude.canSubmitUsage("❯  /usage     Show session cost, plan usage, and activity stats\n     /usage-credits   Configure usage credits"))
    #expect(!Claude.canSubmitUsage("❯ /usage-credits  Configure usage credits"))
    #expect(!Claude.canSubmitUsage("❯ /usage"))
    #expect(!Claude.canSubmitUsage("Do you trust this folder?\n❯ Yes"))
}

@Test func claudeKeepsTheLastDayOfAWeekVisibleWhenTheDateIsAbbreviated() {
    let current = instant("2026-12-13T16:30:00Z")
    for label in ["5pm", "at 5pm", "today at 5pm"] {
        let screen = "Current week (all models)\n61% used\nResets \(label) (America/Los_Angeles)"
        #expect(Claude.parse(screen, now: current)?.weekly?.reset == end)
    }
    let tomorrow = "Current week\n61% used\nResets tomorrow at 5pm (America/Los_Angeles)"
    #expect(Claude.parse(tomorrow, now: now)?.weekly?.reset == end)
    let expired = "Current week\n61% used\nResets today at 7am (America/Los_Angeles)"
    #expect(Claude.parse(expired, now: current) == nil)
}
