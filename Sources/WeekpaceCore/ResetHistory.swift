import Foundation

/// Keep observed changes distinct from finished weeks. A meter cannot tell
/// us why a date moved or what happened between two checks.
public struct ResetHistory: Equatable, Sendable {
    private static let freshness: TimeInterval = 1800
    public enum Warning: Sendable { case finalDay, previousEstimate }
    public struct Sample: Equatable, Codable, Sendable {
        public let origin: Origin
        public let observed, reset: Date
        public let used: Double

        fileprivate func valid(_ now: Date) -> Bool {
            (0...100).contains(used) && observed <= now && observed < reset
                && reset.timeIntervalSince(observed) <= 604800
        }
    }
    public struct Change: Equatable, Codable, Sendable {
        public let before, after: Sample

        fileprivate func valid(_ now: Date) -> Bool {
            before.valid(now) && after.valid(now) && before.origin == after.origin
                && before.observed < after.observed && after.observed < before.reset
                && after.reset.timeIntervalSince(before.reset) > 6 * 3600
                // Converting a fraction to percent can round an exact five-point drop just below five.
                && before.used - after.used >= 5 - 1e-12
                && now.timeIntervalSince(after.observed) < 28 * 86400
        }
    }
    private struct Archive: Equatable, Codable, Sendable {
        var latest: [Sample] = []
        var changes: [Change] = []
    }
    private var archive = Archive()

    public init(data: Data? = nil, now: Date = Date()) {
        guard let data, data.count <= 16384,
              let saved = try? JSONDecoder().decode(Archive.self, from: data),
              saved.latest.count <= 4, saved.changes.count <= 24,
              Set(saved.latest.map(\.origin)).count == saved.latest.count else { return }
        archive = saved
        prune(now)
    }

    public var data: Data? {
        archive == Archive() ? nil : try? JSONEncoder().encode(archive)
    }

    private mutating func prune(_ now: Date) {
        // A fresh session log can arrive just after the earlier reset. Change.valid
        // checks the observation itself was strictly before that reset.
        archive.latest.removeAll { !$0.valid(now) || now.timeIntervalSince($0.reset) >= Self.freshness }
        archive.changes.removeAll { !$0.valid(now) }
    }

    public mutating func update(_ reports: [Report], now: Date, signedOut: Set<Provider> = []) {
        prune(now)
        // An in-flight check can report a sign-out after the provider leaves the board.
        let excluded = signedOut.union(reports.filter { $0.issue == .signedOut }.map(\.provider))
        archive.latest.removeAll { excluded.contains($0.origin.provider) }
        archive.changes.removeAll { excluded.contains($0.after.origin.provider) }
        for r in reports where !excluded.contains(r.provider) {
            guard !r.stale, let reading = r.reading, let w = r.weekly,
                  reading.origin.provider == r.provider, w.seconds == 604800,
                  now.timeIntervalSince(reading.observed) <= Self.freshness, w.reset > now else { continue }
            let next = Sample(origin: reading.origin, observed: reading.observed, reset: w.reset, used: w.used)
            guard next.valid(now) else { continue }
            if let index = archive.latest.firstIndex(where: { $0.origin == next.origin }) {
                let old = archive.latest[index]
                guard next.observed > old.observed else { continue }
                let shift = Change(before: old, after: next)
                if shift.valid(now) {
                    archive.changes.insert(shift, at: 0)
                    if archive.changes.count > 24 { archive.changes.removeLast() }
                }
                archive.latest[index] = next
            } else {
                archive.latest.append(next)
            }
        }
    }

    public func changes(for provider: Provider, now: Date) -> [Change] {
        archive.changes.filter { $0.after.origin.provider == provider && $0.valid(now) }
            .sorted { $0.after.observed > $1.after.observed }
    }

    /// Old estimates are context only. Never use one to compute remaining time.
    public func warning(_ r: Report) -> Warning? {
        guard !r.stale, !r.blocked, let reading = r.reading, let meter = r.weekly,
              meter.seconds == 604800, meter.used <= 75, meter.reset > r.now else { return nil }
        if meter.reset.timeIntervalSince(r.now) <= 86400 { return .finalDay }
        let prior = changes(for: r.provider, now: r.now).first { $0.after.origin == reading.origin }
        if let prior, abs(prior.after.reset.timeIntervalSince(meter.reset)) <= 300,
           prior.before.reset > r.now, prior.before.reset.timeIntervalSince(r.now) <= 86400 {
            return .previousEstimate
        }
        return nil
    }
}
