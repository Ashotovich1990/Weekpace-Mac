import Foundation
import CoreFoundation

typealias JSON = [String: Any]

public enum Codex {
    // A sign-out survives a relaunch. An outage of the login service must not.
    static func requiresSignIn(_ error: JSON) -> Bool {
        if error["code"] as? Int == 401 { return true }
        guard let message = (error["message"] as? String)?.lowercased() else { return false }
        return ["not signed in", "not logged in", "not authenticated", "unauthorized",
                "login required", "sign in required", "authentication required", "requires authentication",
                "require signing in", "requires signing in", "please sign in", "please log in",
                "must be signed in", "must log in", "run codex login"]
            .contains(where: message.replacingOccurrences(of: "`", with: "").contains)
    }

    public static func parse(_ data: Data, now: Date) -> Reading? {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? JSON,
              let result = message["result"] as? JSON else { return nil }
        let buckets = result["rateLimitsByLimitId"] as? JSON
        guard let rate = (buckets?["codex"] ?? result["rateLimits"]) as? JSON else { return nil }
        return reading(rate, observed: now, origin: .codexCLI)
    }

    static func reading(_ rate: JSON, observed: Date, origin: Origin) -> Reading? {
        if let id = (rate["limitId"] ?? rate["limit_id"]) as? String, id != "codex" { return nil }
        guard rate["primary"] != nil || rate["secondary"] != nil else { return nil }
        // JSONSerialization bridges booleans to NSNumber. A true flag is not 1% usage.
        func number(_ value: Any?) -> NSNumber? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return n
        }
        var week: Meter?
        var other: [Meter] = []
        for key in ["primary", "secondary"] {
            // An absent bucket is valid. A present but broken bucket must fail the
            // refresh so the last good meter stays visible and is marked stale.
            guard let entry = rate[key], !(entry is NSNull) else { continue }
            guard let raw = entry as? JSON,
                  let pct = number(raw["usedPercent"] ?? raw["used_percent"])?.doubleValue,
                  let minutes = number(raw["windowDurationMins"] ?? raw["window_minutes"]) as? Int,
                  (0...100).contains(pct), (1...44640).contains(minutes) else { return nil }
            let rawReset = raw["resetsAt"] ?? raw["resets_at"]
            if minutes < 10080 && pct == 0 && (rawReset == nil || rawReset is NSNull) { continue }
            guard let seconds = number(rawReset)?.doubleValue, seconds.isFinite else { return nil }
            let duration = TimeInterval(minutes * 60)
            let end = Date(timeIntervalSince1970: seconds)
            if minutes < 10080 && pct == 0 && end <= observed { continue }
            guard end > observed, end.timeIntervalSince(observed) <= duration + 2 else { return nil }
            let label = minutes == 10080 ? "Weekly" : (minutes.isMultiple(of: 60) ? "\(minutes / 60)-hour" : "\(minutes)-minute")
            let meter = Meter(label, pct, min(end, observed.addingTimeInterval(duration)), seconds: duration)
            if minutes == 10080 {
                guard week == nil else { return nil }
                week = meter
            } else { other.append(meter) }
        }
        return Reading(origin, observed, week, extras: other)
    }
}
