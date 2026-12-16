import Foundation

public enum Provider: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex = "Codex", claude = "Claude", gemini = "Gemini"
    public var id: Self { self }
}
public enum Origin: String, Codable, Sendable {
    case codexCLI, claudeCLI, codexLog, geminiCLI
    public var provider: Provider {
        switch self {
        case .codexCLI, .codexLog: .codex
        case .claudeCLI: .claude
        case .geminiCLI: .gemini
        }
    }
}
public struct Meter: Codable, Equatable, Sendable {
    public let name: String
    public let used: Double
    public let reset: Date
    public let seconds: TimeInterval
    public init(_ name: String, _ used: Double, _ reset: Date, seconds: TimeInterval = 604800) {
        self.name = name
        self.used = used
        self.reset = reset
        self.seconds = seconds
    }
    public var start: Date { reset.addingTimeInterval(-seconds) }
}
public struct Reading: Codable, Equatable, Sendable {
    public let origin: Origin
    public let observed: Date
    public let weekly: Meter?
    public let extras: [Meter]
    public init(_ origin: Origin, _ observed: Date, _ weekly: Meter?, extras: [Meter] = []) {
        self.origin = origin
        self.observed = observed
        self.weekly = weekly
        self.extras = extras
    }
}
public struct Pace {
    public var targetUsed: Double { min(100, (100 - remaining) + nextDay) }
    public let expected: Double, remaining: Double, nextDay: Double, projected: Double?
    public static func calculate(_ meter: Meter, now: Date) -> Self? {
        let timeLeft = meter.reset.timeIntervalSince(now)
        guard meter.seconds > 0, timeLeft > 0, timeLeft <= meter.seconds,
              (0...100).contains(meter.used) else { return nil }
        let elapsed = meter.seconds - timeLeft
        let fraction = elapsed / meter.seconds
        let remaining = 100 - meter.used
        return Self(expected: 100 * fraction, remaining: remaining,
                    nextDay: remaining * min(1, 86400 / timeLeft),
                    projected: elapsed >= 21600 ? min(100, meter.used / fraction) : nil)
    }
}
public struct Tokens: Equatable, Codable, Sendable {
    public var input: Int, writes: Int, reads: Int, output: Int
    public init(input: Int = 0, writes: Int = 0, reads: Int = 0, output: Int = 0) {
        self.input = input
        self.writes = writes
        self.reads = reads
        self.output = output
    }
    public var total: Int { input + writes + reads + output }
    public static func + (lhs: Tokens, rhs: Tokens) -> Tokens {
        Tokens(input: lhs.input + rhs.input, writes: lhs.writes + rhs.writes,
               reads: lhs.reads + rhs.reads, output: lhs.output + rhs.output)
    }
}
public struct Request: Sendable {
    public let provider: Provider, date: Date, model: String, tokens: Tokens
    /// Display name only. No parent path, prompt text or session ID.
    public let folder: String?
    public init(_ provider: Provider, _ date: Date, _ model: String, _ tokens: Tokens, folder: String? = nil) {
        self.provider = provider
        self.date = date
        self.model = model
        self.tokens = tokens
        self.folder = folder
    }
}
public struct Day: Identifiable, Sendable {
    public let date: Date, codex: Tokens, claude: Tokens, gemini: Tokens
    public subscript(_ provider: Provider) -> Tokens {
        switch provider {
        case .codex: codex
        case .claude: claude
        case .gemini: gemini
        }
    }
    public var id: Date { date }
}
public struct Ledger: Sendable {
    public let requests: [Request]
    public init(_ requests: [Request] = []) { self.requests = requests }
    public func totals(_ provider: Provider, from: Date, until: Date) -> Tokens {
        requests.lazy.filter { $0.provider == provider && $0.date >= from && $0.date < until }
            .map(\.tokens).reduce(Tokens(), +)
    }
    public func days(_ count: Int, now: Date, calendar: Calendar = .current) -> [Day] {
        guard count > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        let starts = (1-count...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        var groups: [Date: [Provider: Tokens]] = [:]
        for r in requests where r.date <= now && r.date >= (starts.first ?? today) {
            let day = calendar.startOfDay(for: r.date)
            groups[day, default: [:]][r.provider] = (groups[day]?[r.provider] ?? Tokens()) + r.tokens
        }
        return starts.map { Day(date: $0, codex: groups[$0]?[.codex] ?? Tokens(),
                                 claude: groups[$0]?[.claude] ?? Tokens(),
                                 gemini: groups[$0]?[.gemini] ?? Tokens()) }
    }
}
