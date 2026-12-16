import Foundation
import SQLite3
import Testing
@testable import WeekpaceCore

private func varint(_ value: Int) -> [UInt8] {
    var n = value
    var bytes: [UInt8] = []
    while n >= 128 { bytes.append(UInt8(n & 127) | 128); n >>= 7 }
    return bytes + [UInt8(n)]
}
private func number(_ tag: Int, _ n: Int) -> [UInt8] { varint(tag << 3) + varint(n) }
private func blob(_ tag: Int, _ data: [UInt8]) -> [UInt8] { varint(tag << 3 | 2) + varint(data.count) + data }
private func sqlBlob(_ data: [UInt8]) -> String {
    "x'" + data.map { String(format: "%02x", $0) }.joined() + "'"
}
private final class LocalGemini {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var sessions: URL { root.appendingPathComponent("conversations") }
    var writer: OpaquePointer?
    var file: URL { sessions.appendingPathComponent("sample.db") }
    let now = Date()
    var store: LogStore { LogStore(codex: root, claude: root, gemini: root) }

    init() throws {
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try exec(file, "CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB); CREATE TABLE steps(metadata BLOB)")
        try exec(root.appendingPathComponent("conversation_summaries.db"), """
        CREATE TABLE conversation_summaries(conversation_id TEXT,workspace_uris TEXT);
        INSERT INTO conversation_summaries VALUES ('sample','["file:///private/name/My%20Analysis"]')
        """)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    func exec(_ url: URL, _ statement: String) throws {
        if url == file, let writer {
            try #require(sqlite3_exec(writer, statement, nil, nil, nil) == SQLITE_OK)
            return
        }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
    }
    func add(id: String, age: Int = 900, model: String = "gemini-4-neon",
             label: String? = nil, output: Int = 41, includeStep: Bool = true) throws {
        let usage = number(1, 1525) + number(2, 2200) + number(3, output) + number(4, 7) + number(5, 12000)
            + number(9, 30) + number(10, 11) + blob(11, Array(id.utf8))
        var gen = blob(4, usage) + blob(19, Array(model.utf8))
        if let label { gen += blob(21, Array(label.utf8)) }
        let record = blob(27, [0, 5, 6]) + blob(1, gen)
        let time = number(1, Int(now.timeIntervalSince1970) - age) + number(2, 100_000_000)
        let step = blob(1, time) + blob(9, usage)
        try exec(file, "INSERT INTO gen_metadata(data) VALUES (\(sqlBlob(record)))")
        if includeStep { try exec(file, "INSERT INTO steps VALUES (\(sqlBlob(step)))") }
    }
}

@Test func geminiActivityUsesRequestTimeSeparatesCacheAndCountsReasoningOnce() throws {
    let fixture = try LocalGemini()
    try fixture.add(id: "one")
    try fixture.add(id: "two", age: 86400 * 9)
    try fixture.add(id: "different-service", model: "claude-other")
    try fixture.add(id: "old", age: 86400 * 32)
    try fixture.add(id: "future", age: -86400)
    let copy = fixture.sessions.appendingPathComponent("copy.db")
    try FileManager.default.copyItem(at: fixture.file, to: copy)
    let before = try Data(contentsOf: fixture.file)
    let store = fixture.store
    let result = store.scan(now: fixture.now)
    #expect(result.errors.isEmpty)
    #expect(!result.missing.contains(.gemini))
    #expect(result.ledger.requests.count == 2)
    let report = Report(.gemini, now: fixture.now, ledger: result.ledger)
    let expected = Tokens(input: 2200, writes: 7, reads: 12000, output: 41)
    #expect(report.tokens == expected)
    #expect(report.models.first?.name == "gemini-4-neon")
    #expect(report.activity[1].tokens == expected)
    #expect(report.activity.first?.folders.first?.name == "My Analysis")
    #expect(result.ledger.days(7, now: fixture.now).map { $0[.gemini].total }.reduce(0,+) == expected.total)
    #expect(try Data(contentsOf: fixture.file) == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.sessions.path).count == 2)
    #expect(store.scan(now: fixture.now).ledger.requests.count == 2)
    try fixture.add(id: "new")
    #expect(store.scan(now: fixture.now).ledger.requests.count == 3)
    try FileManager.default.removeItem(at: fixture.file)
    #expect(store.scan(now: fixture.now).ledger.requests.count == 2)
}

@Test func geminiSkipsDamagedUsageAndDoesNotGuessMissingTimes() throws {
    let fixture = try LocalGemini()
    try fixture.add(id: "good")
    try fixture.add(id: "inconsistent", output: 709)
    try fixture.add(id: "missing-step", includeStep: false)
    try fixture.exec(fixture.file, "INSERT INTO gen_metadata(data) VALUES (x'0afeff'),(x'ffffffffffffffffffffffffffffffffffffffff')")
    let result = fixture.store.scan(now: fixture.now)
    #expect(result.errors == [.gemini])
    #expect(result.ledger.requests.count == 1)
    #expect(result.ledger.requests.first?.tokens.output == 41)
}

@Test func geminiMissingDirectoryAndUnrecognizedDatabaseStayDistinct() throws {
    let fixture = try LocalGemini()
    let missing = LogStore(codex: fixture.root, claude: fixture.root, gemini: fixture.sessions)
    #expect(missing.scan(now: fixture.now).missing.contains(.gemini))
    let other = fixture.sessions.appendingPathComponent("broken.db")
    try Data("not a DB".utf8).write(to: other)
    let report = fixture.store.scan(now: fixture.now)
    #expect(!report.missing.contains(.gemini))
    #expect(report.errors == [.gemini])
    #expect(report.ledger.requests.isEmpty)
}

@Test func geminiReadsCommittedActivityWhileAGYIsOpen() throws {
    let fixture = try LocalGemini()
    let store = fixture.store
    var writer: OpaquePointer?
    try #require(sqlite3_open(fixture.file.path, &writer) == SQLITE_OK)
    fixture.writer = writer
    defer { sqlite3_close(writer) }
    try #require(sqlite3_exec(writer, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0", nil, nil, nil) == SQLITE_OK)
    try fixture.add(id: "one")
    #expect(store.scan(now: fixture.now).ledger.requests.count == 1)
    let old = try Data(contentsOf: fixture.file)
    try fixture.add(id: "two")
    let scan = store.scan(now: fixture.now)
    #expect(scan.ledger.requests.count == 2)
    #expect(scan.errors.isEmpty)
    #expect(try Data(contentsOf: fixture.file) == old)
    try #require(sqlite3_exec(writer, "BEGIN; DELETE FROM gen_metadata", nil, nil, nil) == SQLITE_OK)
    #expect(store.scan(now: fixture.now).ledger.requests.count == 2)
    try #require(sqlite3_exec(writer, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
}

@Test func geminiUsesTheModelLabelWhenPresentAndFallsBackToTheID() throws {
    let fixture = try LocalGemini()
    try fixture.add(id: "a", label: "Gemini 4 Neon (XHigh)")
    try fixture.add(id: "b", label: "bad\nlabel")
    let scan = fixture.store.scan(now: fixture.now)
    #expect(scan.errors.isEmpty)
    #expect(scan.ledger.requests.map(\.model).sorted() == ["Gemini 4 Neon (XHigh)", "gemini-4-neon"])
}

@Test func geminiMarksActivityIncompleteIfTheModelIsMissing() throws {
    let fixture = try LocalGemini()
    try fixture.add(id: "unknown", model: "")
    let scan = fixture.store.scan(now: fixture.now)
    #expect(scan.errors == [.gemini])
    #expect(scan.ledger.requests.isEmpty)
}
