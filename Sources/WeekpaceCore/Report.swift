import Foundation

public enum Metric: String, CaseIterable, Identifiable, Sendable {
    case total = "All tokens", fresh = "Exclude cache reads", output = "Output only"
    public var id: Self { self }
    public func count(_ day: Day, focus: Provider?) -> Int {
        if let focus { return count(day[focus]) }
        return Provider.allCases.reduce(0) { $0 + count(day[$1]) }
    }
    public func count(_ tokens: Tokens) -> Int {
        switch self {
        case .total: return tokens.total
        case .fresh: return tokens.total - tokens.reads
        case .output: return tokens.output
        }
    }
}
public struct ModelUse: Identifiable, Sendable {
    public let name: String, tokens: Tokens
    public var id: String { name }
}
public struct Report: Identifiable {
    public let provider: Provider, now: Date
    public var id: Provider { provider }
    public var weekly: Meter?
    public var pace: Pace?
    public var extras: [Meter] = []
    public var reading: Reading?
    public var issue: LimitIssue?
    public var stale = false
    public var models: [ModelUse] = []
    public let activity: [ActivityWeek]
    public var tokens = Tokens()
    public var start: Date
    public var blocked = false
    public init(_ provider: Provider, now: Date, ledger: Ledger = Ledger(), live: Reading? = nil,
                log: Reading? = nil, issue: LimitIssue? = nil) {
        self.provider = provider
        self.now = now
        self.issue = issue
        let recent = [live, provider == .codex ? log : nil].compactMap { $0 }
            .filter { $0.origin.provider == provider && $0.observed <= now }
            .max { $0.observed < $1.observed }
        reading = recent
        if let meter = recent?.weekly, let rate = Pace.calculate(meter, now: now) {
            weekly = meter
            pace = rate
        }
        extras = (recent?.extras ?? []).filter { Pace.calculate($0, now: now) != nil }
        blocked = extras.contains { $0.seconds < 604800 && $0.used >= 100 }
        if let recent {
            // A recent log can bridge a timeout, but cannot prove that a signed-out
            // account is usable again.
            stale = issue == .signedOut || now.timeIntervalSince(recent.observed) > 1800
                || (issue != nil && recent.origin != .codexLog)
        }
        let from = weekly?.start ?? now.addingTimeInterval(-604800)
        start = from
        activity = ActivityWeek.recent(ledger, provider: provider, from: from, now: now)
        var groups: [String: Tokens] = [:]
        for r in ledger.requests where r.provider == provider && r.date >= from && r.date <= now {
            tokens = tokens + r.tokens
            groups[r.model] = (groups[r.model] ?? Tokens()) + r.tokens
        }
        models = groups.map { ModelUse(name: $0.key, tokens: $0.value) }.sorted {
            $0.tokens.total == $1.tokens.total ? $0.name < $1.name : $0.tokens.total > $1.tokens.total
        }
    }
    /// Percentage points per hour needed to finish the current weekly allowance.
    public var hourlyTarget: Double? {
        guard !blocked, !stale, let weekly, let pace, pace.remaining > 0 else { return nil }
        let hours = weekly.reset.timeIntervalSince(now) / 3600
        guard hours.isFinite, hours > 0 else { return nil }
        let target = pace.remaining / hours
        return target.isFinite ? target : nil
    }
    /// A low session balance can interrupt work before the reported balance reaches zero.
    /// A model-specific week does not constrain the whole account.
    public var sessionWarning: Meter? {
        guard !stale else { return nil }
        return extras.filter { $0.seconds < 86400 && $0.used >= 90 }.max { $0.used < $1.used }
    }

    /// The plan with the highest usable hourly target. Model caps are independent.
    public static func priority(_ reports: [Report]) -> Provider? {
        reports.compactMap { report -> (Provider, Double)? in
            guard report.sessionWarning == nil else { return nil }
            return report.hourlyTarget.map { (report.provider, $0) }
        }.max { $0.1 < $1.1 }?.0
    }
}
