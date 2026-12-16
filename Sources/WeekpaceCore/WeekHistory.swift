import Foundation

/// Optional, local last observations. The measurement can precede reset by hours or days.
public struct WeekHistory: Equatable, Sendable {
    private static let week: TimeInterval = 7 * 86400

    // Avoid retaining arbitrary CLI output as a model or account name.
    public enum Scope: String, Codable, CaseIterable, Sendable {
        case codex = "Codex", gemini = "Gemini", claude = "Claude", fable = "Fable", opus = "Opus", sonnet = "Sonnet"
        public var provider: Provider { Provider(rawValue: rawValue) ?? .claude }
        public var label: String { self == .claude ? "All models" : rawValue }
    }

    public struct Check: Codable, Equatable, Sendable, Identifiable {
        public let scope: Scope
        public let observed: Date
        public let reset: Date
        public let used: Double
        public var id: String { scope.rawValue + String(reset.timeIntervalSinceReferenceDate) }

        fileprivate func valid(at now: Date) -> Bool {
            let gap = reset.timeIntervalSince(observed)
            return (0...100).contains(used) && observed <= now && gap > 0 && gap <= week
                && now.timeIntervalSince(reset) < 4 * week
        }
    }

    private var records: [Check] = []
    public init() {}

    public init(data: Data?, now: Date) {
        guard let data, data.count <= 8192,
              let checks = try? JSONDecoder().decode([Check].self, from: data),
              checks.count <= 5 * Scope.allCases.count else { return }
        records = checks
        compact(at: now)
    }

    public var data: Data? { records.isEmpty ? nil : try? JSONEncoder().encode(records) }

    /// Multiple redraws of the same reading do not change the time last seen.
    public mutating func update(_ reports: [Report], now: Date) {
        for report in reports {
            guard !report.stale, let reading = report.reading, reading.observed <= now,
                  now.timeIntervalSince(reading.observed) <= 1800,
                  reading.origin.provider == report.provider else { continue }
            if let meter = report.weekly, let scope = Scope(rawValue: report.provider.rawValue) {
                add(scope, meter, reading.observed)
            }
            if report.provider == .claude {
                for meter in report.extras {
                    let label = meter.name.lowercased()
                    if let scope = [Scope.fable, .opus, .sonnet].first(where: {
                        label == $0.rawValue.lowercased() || label == $0.rawValue.lowercased() + " only"
                    }) {
                        add(scope, meter, reading.observed)
                    }
                }
            }
        }
        compact(at: now)
    }

    public func finished(_ provider: Provider, now: Date) -> [Check] {
        records.filter { $0.scope.provider == provider && $0.reset <= now && $0.valid(at: now) }
            .sorted { $0.reset == $1.reset ? $0.scope.rawValue < $1.scope.rawValue : $0.reset > $1.reset }
    }

    private mutating func add(_ scope: Scope, _ meter: Meter, _ observed: Date) {
        guard meter.seconds == Self.week else { return }
        records.append(Check(scope: scope, observed: observed, reset: meter.reset, used: meter.used))
    }

    private mutating func compact(at now: Date) {
        // On identical timestamps, keep the last correction supplied.
        let valid = records.reversed().filter { $0.valid(at: now) }.sorted { $0.observed > $1.observed }
        records = []
        for scope in Scope.allCases {
            var newer: Check?
            var completed = 0
            for check in valid where check.scope == scope {
                if let newer {
                    // A corrected reset can arrive just after the previous prediction, including
                    // a repeated DST hour. Count resets within a day as one weekly period.
                    guard check.reset <= newer.observed,
                          newer.reset.timeIntervalSince(check.reset) > 86400 else { continue }
                }
                if check.reset <= now {
                    guard completed < 4 else { break }
                    completed += 1
                }
                records.append(check)
                newer = check
            }
        }
    }
}
