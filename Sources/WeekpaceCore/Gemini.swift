import Foundation

/// Antigravity CLI v1.5.22+. "usage" at the top level measures the command itself.
/// Account quotas are the remaining fractions in command.data.groups.
public enum Gemini {
    private struct Bucket: Decodable {
        let id: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?
    }
    private struct Envelope: Decodable {
        struct Command: Decodable {
            struct Body: Decodable {
                struct Group: Decodable {
                    let name: String
                    let buckets: [Bucket]
                }
                let groups: [Group]
            }
            let name: String
            let data: Body?
        }
        let status: String
        let command: Command?
        let response: String?
    }

    public static func parse(_ data: Data, now: Date) throws -> Reading {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let result = try? decoder.decode(Envelope.self, from: data) else { throw LimitIssue.unexpected }
        guard result.status == "SUCCESS" else {
            let message = result.response?.lowercased() ?? ""
            if ["agy login", "not logged in", "not signed in", "authentication required"].contains(where: message.contains) {
                throw LimitIssue.signedOut
            }
            throw LimitIssue.unexpected
        }
        guard let command = result.command, command.name == "usage", let groups = command.data?.groups
        else { throw LimitIssue.unexpected }

        // Never join quotas belonging to other model families, even for a Google account.
        let buckets = groups.filter { $0.name.lowercased() == "gemini models" }.flatMap(\.buckets)
        func meter(id: String, window: String, label: String, seconds: TimeInterval, canBeIdle: Bool = false) throws -> Meter? {
            let matches = buckets.filter { $0.id == id }
            guard let bucket = matches.first else { return nil }
            guard matches.count == 1, bucket.window == window,
                  let fraction = bucket.remainingFraction, (0...1).contains(fraction)
            else { throw LimitIssue.unexpected }
            // The five-hour clock may not have started yet. Only skip a fully unused
            // secondary allowance. The weekly window always needs a valid future end.
            let idle = canBeIdle && fraction == 1
            if idle && bucket.resetTime == nil { return nil }
            guard let timestamp = bucket.resetTime,
                  let end = (try? Date(timestamp, strategy: .iso8601))
                    ?? (try? Date(timestamp, strategy: .iso8601.time(includingFractionalSeconds: true)))
            else { throw LimitIssue.unexpected }
            if idle && end <= now { return nil }
            guard end > now, end.timeIntervalSince(now) <= seconds + 2 else { throw LimitIssue.unexpected }
            // Some responses round the reset up to a whole second on a fresh allowance.
            return Meter(label, (1 - fraction) * 100, min(end, now.addingTimeInterval(seconds)), seconds: seconds)
        }
        guard let week = try meter(id: "gemini-weekly", window: "weekly", label: "Weekly", seconds: 604800)
        else { throw LimitIssue.unexpected }
        let short = try meter(id: "gemini-5h", window: "5h", label: "5-hour", seconds: 18000, canBeIdle: true)
        return Reading(.geminiCLI, now, week, extras: [short].compactMap { $0 })
    }
}
