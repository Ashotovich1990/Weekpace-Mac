import Foundation

typealias JSON = [String: Any]

public enum Codex {
    public static func parse(_ data: Data, now: Date) -> Reading? {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let result = message["result"] as? JSON else { return nil }
        let buckets = result["rateLimitsByLimitId"] as? JSON
        guard let rate = (buckets?["codex"] ?? result["rateLimits"]) as? JSON else { return nil }
        return reading(rate, observed: now, origin: .codexCLI)
    }

    static func reading(_ rate: JSON, observed: Date, origin: Origin) -> Reading? {
        if let id = (rate["limitId"] ?? rate["limit_id"]) as? String, id != "codex" { return nil }
        var week: Meter?
        var other: [Meter] = []
        for key in ["primary", "secondary"] {
            guard let raw = rate[key] as? JSON,
                  let pct = (raw["usedPercent"] ?? raw["used_percent"]) as? Double,
                  let minutes = (raw["windowDurationMins"] ?? raw["window_minutes"]) as? Int,
                  let seconds = (raw["resetsAt"] ?? raw["resets_at"]) as? Double,
                  (0...100).contains(pct), (1...44640).contains(minutes) else { continue }
            let end = Date(timeIntervalSince1970: seconds)
            let label = minutes == 10080 ? "Weekly" : (minutes.isMultiple(of: 60) ? "\(minutes / 60)-hour" : "\(minutes)-minute")
            let meter = Meter(label, pct, end, seconds: TimeInterval(minutes * 60))
            guard end > observed, meter.start <= observed else { continue }
            if minutes == 10080 { week = meter } else { other.append(meter) }
        }
        return Reading(origin, observed, week, extras: other)
    }
}
