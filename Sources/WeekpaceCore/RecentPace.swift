import Foundation

/// Recent weekly pace from the provider's own plan meter. It never derives a percentage from token counts.
///
/// The current weekly reading is compared with the oldest compatible one from the last three hours that is
/// at least an hour older. Compatible means the same provider, source, meter name, window and reset.
/// Readings from the CLI and from session logs are never mixed, because they can round differently.
/// Holds only a few thinned readings per source in memory. Nothing is logged or saved.
public struct RecentPace: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// No usable current weekly meter for this provider.
        case noWeek
        /// The reading is over 30 minutes old or its last refresh failed.
        case stale
        /// The week is used up until it resets.
        case full
        /// A short limit is at 100%, so recent work says little about the week.
        case blocked
        /// Under an hour of compatible readings from this source in the last three hours.
        case collecting
        /// Older than, or different from, a reading already seen from this source at the same time.
        case inconsistent
    }
    public struct Comparison: Equatable, Sendable {
        /// Observation times of the earlier and the current reading.
        public let from: Date, to: Date
        /// Percentage points used between the two readings, and the same per hour.
        public let change: Double, rate: Double
        /// Points per hour from now that would use the rest of the week by its reset.
        public let required: Double
        /// Weekly use at reset if `rate` holds from now, capped at 100.
        public let finish: Double
        public var hours: Double { to.timeIntervalSince(from) / 3600 }
        public var fastEnough: Bool { rate >= required }
    }
    public enum Outcome: Equatable, Sendable {
        case measured(Comparison)
        /// The same percentage at both ends. A rounded meter can hide some use, so there is no rate or forecast.
        case unchanged(from: Date, to: Date, required: Double)
        case unavailable(Reason)
    }

    /// Observed movement only. The provider does not tell us why a number changed.
    public struct Change: Equatable, Sendable {
        public enum Kind: Sendable { case sameReset, movedReset, newWeek }
        public let kind: Kind
        public let previous: Double, current: Double
        public let previousReset: Date, reset: Date, observed: Date
    }
    private var changes: [Origin: Change] = [:]

    public func change(for report: Report) -> Change? {
        guard !report.stale, let sample = Sample(report, for: provider),
              let change = changes[sample.origin], change.reset == sample.meter.reset,
              change.observed <= sample.observed,
              report.now.timeIntervalSince(change.observed) <= Self.horizon else { return nil }
        return change
    }

    static let horizon: TimeInterval = 10800, minimum: TimeInterval = 3600, fresh: TimeInterval = 1800
    /// One kept reading per 10 minutes plus the newest: at most 20 per source inside the horizon.
    static let spacing: TimeInterval = 600, capacity = 24

    public let provider: Provider
    private(set) var samples: [Origin: [Sample]] = [:]

    public init(_ provider: Provider) { self.provider = provider }

    /// Records the report's weekly reading if it is a new observation. Safe to call on every redraw.
    public mutating func update(_ report: Report) {
        guard report.provider == provider else { return }
        if report.issue == .signedOut {
            // Even if the reset time is identical, the next login may be a different account.
            samples.removeAll()
            changes.removeAll()
            return
        }
        let now = report.now
        // Forget readings that are now in the future after a clock change, or too old to compare.
        changes = changes.filter { $0.value.observed <= now && now.timeIntervalSince($0.value.observed) <= Self.horizon }
        samples = samples.compactMapValues { list in
            let kept = list.filter { $0.observed <= now && now.timeIntervalSince($0.observed) <= Self.horizon }
            return kept.isEmpty ? nil : kept
        }
        guard let new = Sample(report, for: provider), now.timeIntervalSince(new.observed) <= Self.horizon
        else { return }
        var list = samples[new.origin] ?? []
        if let last = list.last {
            guard new.observed > last.observed else { return }       // a repeat or out of order
            // A correction or account switch can lower a meter without moving its reset.
            if !last.sameWeek(new) || new.meter.used < last.meter.used {
                changes[new.origin] = nil
                if last.meter.name == new.meter.name, new.meter.used < last.meter.used {
                    let kind: Change.Kind = last.meter.reset == new.meter.reset ? .sameReset
                        : (last.meter.reset <= new.observed ? .newWeek : .movedReset)
                    changes[new.origin] = Change(kind: kind, previous: last.meter.used, current: new.meter.used,
                                                 previousReset: last.meter.reset, reset: new.meter.reset,
                                                 observed: new.observed)
                }
                list.removeAll(keepingCapacity: true)
            }
        }
        // The newest reading moves forward until it is `spacing` past the one before it, then stays.
        if list.count >= 2, list[list.count - 1].observed.timeIntervalSince(list[list.count - 2].observed) < Self.spacing {
            list[list.count - 1] = new
        } else {
            list.append(new)
        }
        samples[new.origin] = Array(list.suffix(Self.capacity))
    }

    /// Read-only. Compares the report's current weekly reading with the recorded ones.
    public func compare(_ report: Report) -> Outcome {
        guard let current = Sample(report, for: provider) else { return .unavailable(.noWeek) }
        let now = report.now, used = current.meter.used
        guard !report.stale, now.timeIntervalSince(current.observed) <= Self.fresh else {
            return .unavailable(.stale)
        }
        guard used < 100 else { return .unavailable(.full) }
        guard !report.blocked else { return .unavailable(.blocked) }
        let list = samples[current.origin] ?? []
        guard list.allSatisfy({ $0.observed < current.observed || $0 == current }) else {
            return .unavailable(.inconsistent)
        }
        if let last = list.last, !last.sameWeek(current) || used < last.meter.used {
            return .unavailable(.collecting)
        }
        guard let base = list.first(where: {
            $0.sameWeek(current) && $0.meter.used <= used && now.timeIntervalSince($0.observed) <= Self.horizon
                && current.observed.timeIntervalSince($0.observed) >= Self.minimum
        }) else { return .unavailable(.collecting) }
        let left = current.meter.reset.timeIntervalSince(now) / 3600
        guard let required = report.hourlyTarget else { return .unavailable(.noWeek) }
        let change = used - base.meter.used
        guard change > 0 else { return .unchanged(from: base.observed, to: current.observed, required: required) }
        let rate = change / (current.observed.timeIntervalSince(base.observed) / 3600)
        return .measured(Comparison(from: base.observed, to: current.observed, change: change, rate: rate,
                                    required: required, finish: min(100, used + rate * left)))
    }

    struct Sample: Equatable, Sendable {
        let origin: Origin, observed: Date, meter: Meter

        /// The report's weekly meter, only when it belongs to this provider's own reading and is valid now.
        init?(_ report: Report, for provider: Provider) {
            guard report.provider == provider, let reading = report.reading, let meter = report.weekly
            else { return nil }
            let owner = reading.origin.provider
            let observed = reading.observed
            guard owner == provider, reading.weekly == meter, meter.seconds == 604800,
                  !meter.name.isEmpty, meter.name.utf8.count <= 64, observed.timeIntervalSinceReferenceDate.isFinite,
                  observed >= meter.start, observed <= report.now,
                  Pace.calculate(meter, now: report.now) != nil else { return nil }
            origin = reading.origin
            self.observed = observed
            self.meter = meter
        }
        func sameWeek(_ other: Sample) -> Bool {
            meter.name == other.meter.name && meter.reset == other.meter.reset && meter.seconds == other.meter.seconds
        }
    }
}
