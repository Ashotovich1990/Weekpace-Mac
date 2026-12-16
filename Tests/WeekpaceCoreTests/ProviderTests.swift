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
        let prefix = source.hasPrefix("#!") ? "" : "#!/bin/sh\n"
        try (prefix + source + "\n").write(to: url, atomically: true, encoding: .utf8)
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

private extension CommandFixture {
    func install(_ relative: String, _ text: String) throws {
        let target = path.appendingPathComponent(relative)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = try executable(text)
        try fm.moveItem(at: temp, to: target)
    }
}

@Test func nvmDiscoveryIsPassiveAndUsesTheRuntimeBesideTheChosenCLI() throws {
    let fixture = try CommandFixture()
    let node = #"""
    touch "$HOME/started"
    [ "$2" = "app-server" ] || exit 2
    read -r init; read -r ready; read -r limits
    reset=$(($(date +%s)+86400))
    printf '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":29,"windowDurationMins":10080,"resetsAt":%d}}}}\n' "$reset"
    """#
    try fixture.install(".nvm/versions/node/v22.10.0/bin/node", node)
    try fixture.install(".nvm/versions/node/v22.10.0/bin/codex", "#!/usr/bin/env node")
    let bin = fixture.path.appendingPathComponent(".nvm/versions/node/v22.10.0/bin/codex")
    try fixture.install(".nvm/versions/node/v22.9.0/bin/codex", "exit 9")
    try fixture.install(".nvm/versions/node/v22.9.0/bin/node", "exit 9")
    try fixture.install(".nvm/versions/node/v24.0.0/bin/node", "exit 24")
    try fixture.install(".nvm/versions/node/v22.10.0/bin/claude", "touch \"$HOME/started\"")
    try fixture.install(".nvm/versions/node/not-a-version/bin/codex", "exit 3")
    let providers = Providers(home: fixture.path)
    #expect(providers.installed.contains(.claude))
    let marker = fixture.path.appendingPathComponent("started")
    #expect(!fixture.fm.fileExists(atPath: marker.path))
    // Check the selection before launching, so no global CLI can run in this test.
    let chosen = try #require(CLIPaths(home: fixture.path).executable(for: .codex))
    try #require(chosen.path == bin.path)
    let result = try providers.refresh(.codex)
    #expect(result.weekly?.used == 29)
    #expect(fixture.fm.fileExists(atPath: marker.path))
}

@Test func nvmDefaultAndStandaloneUserCommandsHavePredictablePrecedence() throws {
    let fixture = try CommandFixture()
    let alias = fixture.path.appendingPathComponent(".nvm/alias/default")
    try fixture.fm.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
    for v in ["v20.12.0", "v20.7.1", "v22.1.2"] {
        try fixture.install(".nvm/versions/node/\(v)/bin/agy", "exit 0")
    }
    try "20\n".write(to: alias, atomically: true, encoding: .utf8)
    #expect(CLIPaths(home: fixture.path).executable(for: .gemini)?.path.hasSuffix("v20.12.0/bin/agy") == true)
    try "../other\n".write(to: alias, atomically: true, encoding: .utf8)
    #expect(CLIPaths(home: fixture.path).executable(for: .gemini)?.path.hasSuffix("v22.1.2/bin/agy") == true)
    try fixture.install(".local/bin/agy", "exit 0")
    #expect(CLIPaths(home: fixture.path).executable(for: .gemini)?.path == fixture.path.appendingPathComponent(".local/bin/agy").path)
}

@Test func userNodeInstallsCanBeFoundWithoutAShellOrAProjectScan() throws {
    for dir in [".local/share/fnm/node-versions/v20.1.0/installation/bin",
                "Library/Application Support/fnm/node-versions/v22.0.1/installation/bin",
                ".local/share/mise/installs/node/22.7.0/bin", ".asdf/installs/nodejs/20.0.0/bin",
                "Library/pnpm", ".local/share/pnpm"] {
        let fixture = try CommandFixture()
        try fixture.install(dir + "/claude", "touch \"$HOME/should-not-run\"")
        #expect(CLIPaths(home: fixture.path).executable(for: .claude)?.path == fixture.path.appendingPathComponent(dir + "/claude").path)
        #expect(!fixture.fm.fileExists(atPath: fixture.path.appendingPathComponent("should-not-run").path))
    }
}

@Test func aClaudeIdleSessionInTheTerminalCanCoexistWithALiveWeeklyMeter() throws {
    let fixture = try CommandFixture()
    let script = try fixture.executable(#"""
    stty raw -echo
    printf 'Claude Code\r\nSafe mode\r\n❯ '
    test "$(dd bs=1 count=6 2>/dev/null)" = /usage || exit 3
    printf '\r\n❯ /usage  Show session cost, plan usage, and activity stats\r\n'
    dd bs=1 count=1 >/dev/null 2>/dev/null
    reset=$(TZ=UTC date -v+1d '+%b %e at %H:%M')
    printf '\033[2J\033[HCurrent session\r\n0%% used\r\nStarts when a message is sent\r\nCurrent week (all models)\r\n43%% used\r\nResets %s (UTC)\r\n' "$reset"
    exec /bin/sleep 6
    """#)
    let reading = try Providers(home: fixture.path).execute(.claude, binary: script, directory: fixture.path, timeout: 4)
    #expect(reading.weekly?.used == 43 && reading.extras.isEmpty)
}

@Test func trustedFolderPrefersAnOrdinaryProjectOverProtectedLocations() throws {
    let fixture = try CommandFixture()
    let desktop = fixture.path.appendingPathComponent("Desktop/a")
    let project = fixture.path.appendingPathComponent("code/full-project")
    for url in [desktop, project] {
        try fixture.fm.createDirectory(at: url, withIntermediateDirectories: true)
    }
    let value = ["projects": [desktop.path: ["hasTrustDialogAccepted": true],
                              project.path: ["hasTrustDialogAccepted": true]]]
    try JSONSerialization.data(withJSONObject: value).write(to: fixture.path.appendingPathComponent(".claude.json"))
    #expect(Providers(home: fixture.path).trustedFolder()?.path == project.path)
}

@Test func codexOnlyPersistsExplicitAuthenticationFailures() throws {
    let fixture = try CommandFixture()
    let cases: [(String, Int, LimitIssue)] = [
        ("Authentication service timed out", -32000, .unexpected),
        ("Unable to check whether the user is signed in", -32000, .unexpected),
        ("Login server unavailable", -32000, .unexpected),
        ("Rate limits require signing in with ChatGPT", -32000, .signedOut),
        ("Not logged in", -32000, .signedOut),
        ("Please run codex login", -32000, .signedOut),
        ("Codex account authentication required to read rate limits", -32600, .signedOut),
        ("ChatGPT authentication required to read rate limits", -32600, .signedOut),
        ("Unauthorized", 401, .signedOut)
    ]
    for (message, code, expected) in cases {
        let script = try fixture.executable("""
        read -r init; read -r ready; read -r limits
        echo '{"id":1,"error":{"code":\(code),"message":"\(message)"}}'
        """)
        #expect(throws: expected) {
            try Providers(home: fixture.path).execute(.codex, binary: script, directory: fixture.path, timeout: 2)
        }
    }
}

@Test func standaloneNpmShimCanUseANodeVersionInstalledUnderNvm() throws {
    let fixture = try CommandFixture()
    try fixture.install(".npm-global/bin/agy", "#!/usr/bin/env node")
    try fixture.install(".nvm/versions/node/v22.1.0/bin/node", #"""
    [ "$2" = "usage" ] || exit 2
    reset=$(date -u -v+1d '+%Y-%m-%dT%H:%M:%SZ')
    printf '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.5,"reset_time":"%s"}]}]}}}' "$reset"
    """#)
    try #require(CLIPaths(home: fixture.path).executable(for: .gemini)?.path == fixture.path.appendingPathComponent(".npm-global/bin/agy").path)
    #expect(try Providers(home: fixture.path).refresh(.gemini).weekly?.used == 50)
}
