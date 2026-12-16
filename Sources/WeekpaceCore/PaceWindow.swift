import Foundation

/// Pacing for one narrower limit on its own clock. The share of one meter is never added to another.
public struct PaceWindow {
    public enum Advice: Equatable {
        /// Share to reach within 24 hours, or by this window's own reset when that comes first.
        case target(Double, byReset: Bool)
        /// This limit is used up until its reset. `othersOpen` means the rest of the plan still has room.
        case reached(othersOpen: Bool)
        /// Short windows, out-of-date readings and blocked plans show remaining use only.
        case noTarget
    }
    public let meter: Meter
    public let pace: Pace
    public let timeLeft: TimeInterval
    /// Under a day, like the 5-hour session. Only a multi-day window gets a daily target.
    public let short: Bool
    /// A model-only week beside the account-wide week. Its use counts toward both.
    public let shared: Bool
    public let advice: Advice
    public var remaining: Double { pace.remaining }

    public init?(_ meter: Meter, in report: Report) {
        guard let pace = Pace.calculate(meter, now: report.now) else { return nil }
        self.meter = meter
        self.pace = pace
        timeLeft = meter.reset.timeIntervalSince(report.now)
        short = meter.seconds < 86400
        shared = !short && report.weekly != nil
        if pace.remaining <= 0 {
            // A full window stays full until it resets. Other models need a fresh, open account week.
            let room = (report.pace?.remaining ?? 0) > 0 && !report.stale && !report.blocked
            advice = .reached(othersOpen: shared && room)
        } else if short || report.stale || report.blocked || report.pace?.remaining == 0 {
            advice = .noTarget
        } else {
            advice = .target(pace.targetUsed, byReset: timeLeft <= 86400)
        }
    }
    /// Every current narrower limit in the report, in the order the provider listed them.
    public static func all(in report: Report) -> [PaceWindow] {
        report.extras.compactMap { PaceWindow($0, in: report) }
    }
}
