import Foundation
import Testing
@testable import WeekpaceCore

private let testHome = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

@Test func folderRowsShareTheReportWeekAndIncludeBothBoundaries() {
    let start = instant("2026-12-07T01:00:00Z")
    let data = Ledger([
        Request(.codex, start.addingTimeInterval(-1), "x", Tokens(input: 800), folder: "app"),
        Request(.codex, start, "x", Tokens(input: 5), folder: "app"),
        Request(.codex, now.addingTimeInterval(-60), "y", Tokens(reads: 3, output: 2), folder: "app"),
        Request(.codex, now, "y", Tokens(output: 7), folder: "web"),
        Request(.codex, now.addingTimeInterval(1), "y", Tokens(output: 900), folder: "web"),
        Request(.claude, now, "y", Tokens(output: 50), folder: "app")
    ])
    let report = Report(.codex, now: now, ledger: data, live: Reading(.codexCLI, now, Meter("All", 11, end)))
    #expect(report.start == start)
    let folders = FolderUsage.current(data, provider: .codex, from: report.start, now: now)
    #expect(folders.map(\.name) == ["app", "web"])
    #expect(folders.first?.tokens == Tokens(input: 5, reads: 3, output: 2))
    #expect(folders.map(\.tokens).reduce(Tokens(), +) == report.tokens)
}

@Test func missingFoldersStaySeparateFromARealUnknownFolder() {
    let data = Ledger([
        Request(.claude, now, "a", Tokens(input: 1)),
        Request(.claude, now, "a", Tokens(input: 3), folder: "/Users/tester/secret/app"),
        Request(.claude, now, "a", Tokens(input: 4), folder: "Unknown"),
        Request(.claude, now, "b", Tokens(input: 4), folder: "Beta"),
        Request(.claude, now, "a", Tokens(input: 5), folder: "zed"),
        Request(.claude, now, "b", Tokens(output: 4), folder: "zed")
    ])
    let folders = FolderUsage.current(data, provider: .claude, from: now, now: now)
    #expect(folders.map(\.name) == ["zed", "Beta", "Unknown", nil])
    #expect(folders.map(\.tokens.total) == [9, 4, 4, 4])
    #expect(Set(folders.map(\.id)).count == 4)
}

@Test func folderNamesExposeOnlyTheFinalComponentAndHideHome() {
    let expected = [
        "/Users/tester/clients/acme/app": "app",
        "/Users/tester/Code/weekpace/": "weekpace",
        "/Volumes/Work/Café ☕": "Café ☕",
        "/tmp/team 👩‍💻": "team 👩‍💻",
        "/tmp/" + String(repeating: "x", count: 64): String(repeating: "x", count: 64),
        "/Users/tester": FolderUsage.homeName,
        "/Users/tester/": FolderUsage.homeName,
        "/users/TESTER": FolderUsage.homeName
    ]
    for (path, name) in expected {
        #expect(FolderUsage.name(for: path, home: testHome) == name)
    }
}

@Test func unsafeOrAmbiguousPathsNeverBecomeNames() {
    let rejected: [String?] = [
        nil, "", "/", "//", "relative/app", "./app", "~/app", "file:///Users/tester/app",
        "//host/share/app", "/a//b", "/Users/tester/./app", "/Users/tester/../other", "/tmp/..",
        "/tmp/bad\u{1B}[31m", "/tmp/new\nline", "/tmp/\u{202E}gpj.exe", "/tmp/zero\u{200B}width",
        "/tmp/   ", "/tmp/" + String(repeating: "x", count: 65)
    ]
    for path in rejected {
        #expect(FolderUsage.name(for: path, home: testHome) == nil)
    }
}
