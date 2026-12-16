import Foundation

/// Local activity in the current provider window and the three preceding seven-day intervals.
public struct ActivityWeek: Identifiable, Sendable {
    public let id: Int
    public let start: Date
    public let end: Date
    public let tokens: Tokens
    public let folders: [FolderUsage]

    static func recent(_ ledger: Ledger, provider: Provider, from start: Date, now: Date) -> [ActivityWeek] {
        let week: TimeInterval = 7 * 86400
        // The boundary instant belongs to the newer period. A request at exactly "now"
        // belongs to the current period, including the first instant following a reset.
        let lower = (0..<4).map { start.addingTimeInterval(-Double($0) * week) }
        var groups = Array(repeating: [Request](), count: lower.count)
        for request in ledger.requests where request.provider == provider && request.date <= now {
            if let index = lower.firstIndex(where: { request.date >= $0 }) {
                groups[index].append(request)
            }
        }
        return lower.indices.map { index in
            let end = index == 0 ? now : lower[index - 1]
            let folders = FolderUsage.grouped(groups[index])
            return ActivityWeek(id: index, start: lower[index], end: end,
                                tokens: folders.map(\.tokens).reduce(Tokens(), +), folders: folders)
        }
    }
}
