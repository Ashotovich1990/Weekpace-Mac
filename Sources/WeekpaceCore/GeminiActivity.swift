import Foundation
import SQLite3

/// Read only the quota-independent usage metadata in Antigravity CLI's local SQLite files.
/// The wire format is internal. Never estimate a turn's date from a file's modification time.
final class GeminiActivity {
    struct Result {
        var requests: [Request] = []
        var incomplete = false
        var missing = false
    }
    private struct FileStamp: Equatable {
        let modified: Date, size: Int, inode: UInt64
        init(_ url: URL) throws {
            let attr = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attr[.type] as? FileAttributeType == .typeRegular,
                  let date = attr[.modificationDate] as? Date, let bytes = attr[.size] as? Int,
                  let id = attr[.systemFileNumber] as? UInt64 else { throw Invalid.metadata }
            (modified, size, inode) = (date, bytes, id)
        }
    }
    private struct Stamp: Equatable {
        let file: FileStamp
        let wal: FileStamp?
        var modified: Date { max(file.modified, wal?.modified ?? .distantPast) }
        init(_ url: URL) throws {
            file = try FileStamp(url)
            let log = URL(fileURLWithPath: url.path + "-wal")
            wal = FileManager.default.fileExists(atPath: log.path) ? try FileStamp(log) : nil
        }
    }

    private struct FileRecord {
        let stamp: Stamp
        let folder: String?
        var entries: [(Data, Request)] = []
        var incomplete = false
    }
    private var index: [URL: FileRecord] = [:]
    private let root: URL
    init(root: URL) {
        // SQLite's NOFOLLOW also checks the parent directories, including macOS's /var alias.
        if let canonical = realpath(root.path, nil) {
            self.root = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            free(canonical)
        } else { self.root = root }
    }

    func scan(cutoff: Date, now: Date) -> Result {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("conversations")
        guard fm.fileExists(atPath: directory.path) else {
            index.removeAll()
            return Result(missing: true)
        }
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles) else { return Result(incomplete: true) }
        var result = Result()
        var folders: [String: String] = [:]
        let summary = root.appendingPathComponent("conversation_summaries.db")
        if fm.fileExists(atPath: summary.path) {
            do {
                try SQLite(summary).read("SELECT conversation_id, workspace_uris FROM conversation_summaries") { stmt in
                    guard let rawID = sqlite3_column_text(stmt, 0), let uris = SQLite.bytes(stmt, 1),
                          let values = try? JSONDecoder().decode([String].self, from: uris),
                          values.count == 1, let uri = URL(string: values[0]), uri.isFileURL, uri.host?.isEmpty != false
                    else { return }
                    folders[String(cString: rawID)] = FolderUsage.name(for: uri.path, home: fm.homeDirectoryForCurrentUser)
                }
            } catch { result.incomplete = true }
        }

        var active = Set<URL>()
        var byID: [Data: Request] = [:]
        // Prefer the most recent copy when a backup with identical response IDs is present.
        let recent = files.filter { $0.pathExtension == "db" }.compactMap { url -> (URL, Stamp)? in
            do {
                let stamp = try Stamp(url)
                return stamp.modified >= cutoff ? (url, stamp) : nil
            } catch { result.incomplete = true; return nil }
        }.sorted { $0.1.modified > $1.1.modified }
        for (url, stamp) in recent {
            let folder = folders[url.deletingPathExtension().lastPathComponent]
            do {
                if index[url]?.stamp != stamp || index[url]?.folder != folder {
                    index[url] = try load(url, stamp: stamp, folder: folder)
                }
            } catch { result.incomplete = true }
            active.insert(url)
            guard let record = index[url] else { continue }
            if record.incomplete { result.incomplete = true }
            // Prefer a known folder, even if a second copy lacks a summary.
            for (id, request) in record.entries where request.date >= cutoff && request.date <= now {
                if byID[id] == nil || (byID[id]?.folder == nil && request.folder != nil) { byID[id] = request }
            }
        }
        result.requests = Array(byID.values)
        index = index.filter { active.contains($0.key) }
        return result
    }

    private func load(_ url: URL, stamp: Stamp, folder: String?) throws -> FileRecord {
        var record = FileRecord(stamp: stamp, folder: folder)
        var dates: [Data: (Date, Tokens)] = [:]
        let db = try SQLite(url)
        try db.read("SELECT metadata FROM steps WHERE metadata IS NOT NULL") { stmt in
            do {
                guard let raw = SQLite.bytes(stmt, 0) else { return }
                let step = try Fields(raw)
                guard let usage = try step.message(9), let entry = try usage.counters(),
                      let time = try step.message(1), let date = try time.date() else { return }
                if dates[entry.id] == nil { dates[entry.id] = (date, entry.tokens) }
            } catch { record.incomplete = true }
        }
        try db.read("SELECT data FROM gen_metadata ORDER BY idx") { stmt in
            do {
                guard let raw = SQLite.bytes(stmt, 0), let generation = try Fields(raw).message(1)
                else { throw Invalid.metadata }
                // Interrupted generations may have no usage at all.
                guard let usage = try generation.message(4), let entry = try usage.counters() else { return }
                guard let model = try generation.geminiModel() else { return }
                guard let (date, counters) = dates[entry.id], entry.tokens == counters else { throw Invalid.metadata }
                record.entries.append((entry.id, Request(.gemini, date, model, counters, folder: folder)))
            } catch { record.incomplete = true }
        }
        return record
    }
}

private enum Invalid: Error { case metadata }

/// One read transaction gives both queries the same snapshot, even during a new turn.
private final class SQLite {
    private let db: OpaquePointer

    init(_ url: URL) throws {
        let fm = FileManager.default
        let live = fm.fileExists(atPath: url.path + "-wal")
        // Do not create missing sidecars, recover journals, or open a DB through a symlink.
        guard !fm.fileExists(atPath: url.path + "-journal"),
              !live || fm.fileExists(atPath: url.path + "-shm") else { throw Invalid.metadata }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW
        var handle: OpaquePointer?
        let path = url.absoluteString + (live ? "?mode=ro" : "?mode=ro&immutable=1")
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let connection = handle,
              sqlite3_db_readonly(connection, "main") == 1,
              sqlite3_exec(connection, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; BEGIN", nil, nil, nil) == SQLITE_OK
        else {
            sqlite3_close(handle)
            throw Invalid.metadata
        }
        db = connection
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 8 * 1024 * 1024)
    }
    deinit { sqlite3_close(db) }

    func read(_ sql: String, row: (OpaquePointer) -> Void) throws {
        var cursor: OpaquePointer?
        defer { sqlite3_finalize(cursor) }
        guard sqlite3_prepare_v2(db, sql, -1, &cursor, nil) == SQLITE_OK, let cursor,
              sqlite3_stmt_readonly(cursor) != 0 else { throw Invalid.metadata }
        while true {
            switch sqlite3_step(cursor) {
            case SQLITE_ROW: row(cursor)
            case SQLITE_DONE: return
            default: throw Invalid.metadata
            }
        }
    }
    static func bytes(_ stmt: OpaquePointer, _ index: Int32) -> Data? {
        guard let ptr = sqlite3_column_blob(stmt, index) else { return nil }
        return Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, index)))
    }
}
/// Only the varint and length-delimited fields used by the counters are interpreted.
/// Unrelated fixed-width fields are skipped. All reads are bounded by this message.
private struct Fields {
    private var numbers: [Int: Int] = [:]
    private var blobs: [Int: Data] = [:]

    init(_ raw: Data) throws {
        var position = raw.startIndex
        func readVarint() throws -> Int {
            var result = 0
            for shift in stride(from: 0, to: 63, by: 7) {
                guard position < raw.endIndex else { throw Invalid.metadata }
                let byte = raw[position]
                position += 1
                result |= Int(byte & 127) << shift
                if byte < 128 { return result }
            }
            throw Invalid.metadata
        }
        while position < raw.endIndex {
            let key = try readVarint()
            let tag = key >> 3
            guard (1...536870911).contains(tag) else { throw Invalid.metadata }
            switch key & 7 {
            case 0: numbers[tag] = try readVarint()
            case 2:
                let size = try readVarint()
                guard size <= raw.endIndex - position else { throw Invalid.metadata }
                blobs[tag] = raw[position..<(position + size)]
                position += size
            case 1, 5:
                position += key & 7 == 1 ? 8 : 4
                guard position <= raw.endIndex else { throw Invalid.metadata }
            default: throw Invalid.metadata
            }
        }
    }

    func message(_ tag: Int) throws -> Fields? { try blobs[tag].map(Fields.init) }
    func date() throws -> Date? {
        guard let seconds = numbers[1] else { return nil }
        let nanos = numbers[2] ?? 0
        guard (1_500_000_000...4_102_444_800).contains(seconds), nanos < 1_000_000_000 else { throw Invalid.metadata }
        return Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9)
    }
    func geminiModel() throws -> String? {
        // #21 is the display name, #19 the model ID. Other model families have separate quotas.
        let names = [21, 19].compactMap { key -> String? in
            guard let bytes = blobs[key], (1...80).contains(bytes.count) else { return nil }
            return String(data: bytes, encoding: .utf8)
        }
        for name in names where name.range(of: #"^(Gemini [A-Za-z0-9 ._()\-]+|gemini-[a-zA-Z0-9._\-]+)$"#,
                                            options: .regularExpression) != nil {
            return name
        }
        if names.isEmpty || names.contains(where: { $0.lowercased().hasPrefix("gemini") }) {
            throw Invalid.metadata
        }
        return nil
    }
    func counters() throws -> (id: Data, tokens: Tokens)? {
        // #1 is the model enum. #3 already includes reasoning (#9) and visible output (#10).
        for key in [2, 3, 4, 5, 9, 10] {
            guard blobs[key] == nil, (numbers[key] ?? 0) <= 1_000_000_000 else { throw Invalid.metadata }
        }
        let output = numbers[3] ?? 0
        guard output == (numbers[9] ?? 0) + (numbers[10] ?? 0) else { throw Invalid.metadata }
        let tokens = Tokens(input: numbers[2] ?? 0, writes: numbers[4] ?? 0,
                            reads: numbers[5] ?? 0, output: output)
        guard tokens.total > 0 else { return nil }
        guard let id = blobs[11], (1...160).contains(id.count) else { throw Invalid.metadata }
        return (Data(id), tokens)
    }
}
