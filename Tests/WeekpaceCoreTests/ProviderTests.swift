import Foundation
import Testing
@testable import WeekpaceCore

private final class CommandFixture {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fm = FileManager.default
    init() throws { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
    deinit { try? fm.removeItem(at: path) }
    func executable(_ source: String) throws -> URL {
        let url = path.appendingPathComponent("test-cli")
        try ("#!/bin/sh\n" + source + "\n").write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}

@Test func codexOnlyReadsLimitsAndIgnoresUnrelatedJSON() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable(#"""
    read -r init
    case "$init" in *'"initialize"'*) ;; *) exit 2;; esac
    case "$init" in *'"version":"1.2.0"'*) exit 6;; esac
    echo '{"id":0,"result":{"userAgent":"test"}}'
    read -r ready
    case "$ready" in *'"initialized"'*) ;; *) exit 3;; esac
    read -r limits
    case "$limits" in *'"account/rateLimits/read"'*) ;; *) exit 4;; esac
    echo '{"method":"account/updated"}'
    reset=$(($(date +%s) + 86400))
    printf '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":63,"windowDurationMins":10080,"resetsAt":%d}}}}\n' "$reset"
    """#)
    let result = try Providers().execute(.codex, binary: script, directory: fixture.path, timeout: 3)
    #expect(result.weekly?.used == 63)
}
@Test func cliIsStoppedOnTimeout() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable("exec /bin/sleep 10")
    let start = Date()
    #expect(throws: LimitIssue.timeout) {
        try Providers().execute(.codex, binary: script, directory: fixture.path, timeout: 0.15)
    }
    #expect(Date().timeIntervalSince(start) < 3)
}
@Test func onlyPreviouslyTrustedLocalDirectoriesCanBeUsed() throws {
    let fixture = try CommandFixture()
    let good = fixture.path.appendingPathComponent("good")
    let bad = fixture.path.appendingPathComponent("a")
    try fixture.fm.createDirectory(at: good, withIntermediateDirectories: true)
    try fixture.fm.createDirectory(at: bad, withIntermediateDirectories: true)
    let config = fixture.path.appendingPathComponent(".claude.json")
    let client = Providers(home: fixture.path)
    #expect(client.trustedFolder() == nil)
    let value = ["projects": [good.path: ["hasTrustDialogAccepted": true], bad.path: ["hasTrustDialogAccepted": false], "/tmp": ["hasTrustDialogAccepted": true]]]
    try JSONSerialization.data(withJSONObject: value).write(to: config)
    #expect(client.trustedFolder()?.standardizedFileURL.path == good.standardizedFileURL.path)
    try fixture.fm.removeItem(at: good)
    #expect(client.trustedFolder() == nil)
}
@Test func claudeStopsAtTrustPromptWithoutChoosingAnAnswer() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable(#"""
    stty raw -echo
    printf 'Quick safety check: Is this a project you created or one you trust?\r\n❯ Yes'
    if dd bs=1 count=1 of=got-input 2>/dev/null; then exit 0; fi
    """#)
    #expect(throws: LimitIssue.noTrustedFolder) {
        try Providers().execute(.claude, binary: script, directory: fixture.path, timeout: 2)
    }
    let input = (try? Data(contentsOf: fixture.path.appendingPathComponent("got-input"))) ?? Data()
    #expect(input.isEmpty)
}

@Test func claudeUsageRefreshIsEphemeralAndWaitsForFinalValues() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable(#"""
    stty raw -echo
    printf 'Claude Code\r\nSafe mode\r\n❯ '
    cmd=$(dd bs=1 count=6 2>/dev/null)
    [ "$cmd" = "/usage" ] || exit 3
    printf '\r\n❯ /usage  Show session cost, plan usage, and activity stats\r\n'
    dd bs=1 count=1 >/dev/null 2>/dev/null
    if [ "$CLAUDE_CODE_SKIP_PROMPT_HISTORY" != 1 ]; then
        echo "$cmd" >> test-history
    fi
    reset=$(TZ=UTC date -v+1d '+%b %e at %H:%M')
    printf '\033[2J\033[HCurrent week (all models)\r\n45%% used\r\nResets %s (UTC)\r\nRefreshing usage…' "$reset"
    /bin/sleep 0.2
    printf '\033[2;2H7\033[4;1H\033[2K'
    exec /bin/sleep 5
    """#)
    let info = try Providers().execute(.claude, binary: script, directory: fixture.path, timeout: 5)
    #expect(info.weekly?.used == 47)
    #expect(!fixture.fm.fileExists(atPath: fixture.path.appendingPathComponent("test-history").path))
}
@Test func geminiCallsOnlyAccountUsageWithoutTrustOrInput() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable(#"""
    test "$#" -eq 2 && test "$1" = usage && test "$2" = --json || exit 3
    test "$PWD" -ef "$HOME" || exit 4
    if read -r x; then exit 5; fi
    reset=$(date -u -v+2d '+%Y-%m-%dT%H:%M:%SZ')
    printf '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":['
    printf '{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.25,"reset_time":"%s"}]}]}}}' "$reset"
    """#)
    let folder = fixture.path.appendingPathComponent(".local/bin")
    try fixture.fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try fixture.fm.moveItem(at: script, to: folder.appendingPathComponent("agy"))
    let reading = try Providers(home: fixture.path).refresh(.gemini)
    #expect(reading.weekly?.used == 75)
    #expect(reading.origin == .geminiCLI)
}

@Test func geminiHandlesExitFailureAndTimeout() throws {
    let fixture = try CommandFixture()
    let client = Providers(home: fixture.path)
    let binary = try fixture.executable("echo 'not a quota'; exit 2")
    #expect(throws: LimitIssue.unexpected) {
        try client.execute(.gemini, binary: binary, directory: fixture.path, timeout: 1)
    }
    _ = try fixture.executable("exec sleep 10")
    #expect(throws: LimitIssue.timeout) {
        try client.execute(.gemini, binary: binary, directory: fixture.path, timeout: 0.15)
    }
}
@Test func detectionDoesNotStartAProviderOrRunAProjectCommand() throws {
    let fixture = try CommandFixture()
    let folder = fixture.path.appendingPathComponent(".local/bin")
    try fixture.fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let script = try fixture.executable("touch \"$HOME/started\"")
    try fixture.fm.moveItem(at: script, to: folder.appendingPathComponent("agy"))
    let providers = Providers(home: fixture.path)
    #expect(providers.installed.contains(.gemini))
    #expect(!fixture.fm.fileExists(atPath: fixture.path.appendingPathComponent("started").path))
}
