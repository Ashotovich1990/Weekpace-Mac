import Foundation
import WeekpaceCore

enum Display {
    static func number(_ count: Int) -> String {
        guard count >= 1000 else { return String(count) }
        var value = Double(count)
        let units = ["", "K", "M", "B", "T"]
        var index = 0
        while value >= 999.95, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        let rounded = value.formatted(.number.precision(.fractionLength(0...(value < 10 ? 2 : 1))))
        return rounded + units[index]
    }
    static func left(_ duration: TimeInterval) -> String {
        guard duration >= 60 else { return "<1m" }
        let minutes = Int(duration / 60)
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24)d" + (hours % 24 > 0 ? " \(hours % 24)h" : "") }
        if hours >= 1 { return "\(hours)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "") }
        return "\(minutes)m"
    }
    static func target(_ report: Report, compact: Bool = false) -> String {
        guard !report.stale, let meter = report.weekly, let pace = report.pace else {
            return "Refresh for target"
        }
        if pace.remaining == 0 { return "Reached" }
        guard let target = report.hourlyTarget else { return "Target paused" }
        if meter.reset.timeIntervalSince(report.now) <= 86400 {
            return "100% · " + rate(target)
        }
        let points = pace.nextDay.formatted(.number.precision(.fractionLength(0...1)))
        let delta = pace.nextDay < 0.05 ? "<" + 0.1.formatted() : "+" + points
        let label = compact ? "" : " used"
        return "\(percent(pace.targetUsed, for: report.provider))\(label) (\(delta) pts)"
    }
    static func rate(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        if value > 999 { return ">999 pts/h" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        if value > 0, value < 0.05 { return "<" + 0.1.formatted(format) + " pts/h" }
        let rounded = value.formatted(format)
        return rounded + (rounded == 1.0.formatted(format) ? " pt/h" : " pts/h")
    }
    static func percent(_ value: Double, for provider: Provider? = nil) -> String {
        if provider == .gemini && value > 0 && value < 100 {
            if value <= 0.005 { return "<" + 0.01.formatted() + "%" }
            if value >= 99.995 { return ">" + 99.99.formatted() + "%" }
            if value < 1 || value > 99 {
                return value.formatted(.number.precision(.fractionLength(0...2))) + "%"
            }
        }
        if value > 0 && value < 0.95 { return "<1%" }
        if value < 100 && value >= 99.95 { return ">99%" }
        return value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
    static func sessionLabel(_ meter: Meter) -> String {
        meter.name == "5-hour" ? "5h" : meter.name
    }
    static func sessionBalance(_ meter: Meter, for provider: Provider) -> String {
        let label = sessionLabel(meter)
        if meter.used >= 100 { return "\(label) limit reached" }
        return "\(label) · \(percent(100 - meter.used, for: provider)) left"
    }
    static func limitSummary(_ report: Report) -> String {
        let weekly = report.weekly.map { percent($0.used, for: report.provider) + " used of weekly limit" }
            ?? "Limit unavailable"
        if report.stale { return weekly + " (last known)" }
        guard let meter = report.sessionWarning else { return weekly }
        return weekly + ", " + sessionBalance(meter, for: report.provider) + ", resets " + when(meter.reset)
    }
    static func changeTitle(_ change: RecentPace.Change) -> String {
        switch change.kind {
        case .sameReset: "Lower reading"
        case .movedReset: "Reset time moved"
        case .newWeek: "New week"
        }
    }
    static func changeDetail(_ change: RecentPace.Change, provider: Provider) -> String {
        let from = percent(change.previous, for: provider)
        let to = percent(change.current, for: provider)
        let start = "\(provider.rawValue) reported \(to) at \(time(change.observed)), down from \(from). "
        switch change.kind {
        case .sameReset:
            return start + "The reset time stayed the same. A provider adjustment or account switch can change the reading."
        case .movedReset:
            return start + "The reset moved from \(when(change.previousReset)) to \(when(change.reset)) before the old window ended."
        case .newWeek:
            return start + "The previous week ended \(when(change.previousReset))."
        }
    }
    static func when(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " · " + time(date)
    }
    static func resetTime(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated)) + " · " + time(date)
    }
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
    static func age(_ date: Date, now: Date) -> String {
        let dt = now.timeIntervalSince(date)
        if dt < 60 { return "just now" }
        return left(dt) + " ago"
    }
    static func issue(_ problem: LimitIssue?, provider: Provider) -> String {
        if provider == .gemini {
            switch problem {
            case .unavailable: return "Install Google Antigravity CLI (agy) and sign in."
            case .signedOut: return "Run agy login in Terminal, then refresh."
            case .unexpected: return "Check agy usage in Terminal. An account sign-in and Antigravity CLI 1.5.22 or later are required."
            default: break
            }
        }
        switch problem {
        case .unavailable: return "\(provider.rawValue) CLI unavailable. Check your installation."
        case .noTrustedFolder: return "Open Claude Code in a project you trust, then refresh."
        case .signedOut: return "Sign in to \(provider.rawValue) in Terminal, then refresh."
        case .timeout: return "The usage check timed out. Try refreshing."
        case .unexpected: return "Couldn’t read the usage screen. Try refreshing."
        case nil: return "No current weekly limit reported."
        }
    }
}
