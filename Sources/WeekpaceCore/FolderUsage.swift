import Foundation

/// Local tokens for one provider week, grouped by the final component of the logged working folder.
/// Only a display name is kept, never a path. Identical names from different parents merge into one row.
public struct FolderUsage: Identifiable, Sendable {
    /// `nil` collects requests without a usable folder. A real folder named "Unknown" stays a separate row.
    public let name: String?
    public let tokens: Tokens
    public var id: String? { name }

    /// Shown instead of the configured home folder, whose name is usually the account name.
    public static let homeName = "Home"
    /// Longer final components are almost always generated or malformed.
    static let maxLength = 64

    /// Same inclusive window as `Report`, so the rows add up to `Report.tokens`.
    public static func current(_ ledger: Ledger, provider: Provider, from: Date, now: Date) -> [FolderUsage] {
        grouped(ledger.requests.filter { $0.provider == provider && $0.date >= from && $0.date <= now })
    }

    static func grouped(_ requests: [Request]) -> [FolderUsage] {
        var groups: [String?: Tokens] = [:]
        for r in requests {
            // A request without a displayable name still contributes to the total.
            let key = r.folder.flatMap { isDisplayable($0) ? $0 : nil }
            groups[key] = (groups[key] ?? Tokens()) + r.tokens
        }
        return groups.map { FolderUsage(name: $0.key, tokens: $0.value) }.sorted {
            guard $0.tokens.total == $1.tokens.total else { return $0.tokens.total > $1.tokens.total }
            switch ($0.name, $1.name) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            default: return false
            }
        }
    }

    /// Display name for a logged working directory, derived from the string alone.
    /// Requires a canonical absolute Unix path. Trailing slashes are allowed. Never touches the
    /// filesystem or the process working directory, and never returns a parent component.
    static func name(for workingDirectory: String?, home: URL) -> String? {
        guard let path = workingDirectory, path.hasPrefix("/"), path.utf8.count <= 1024 else { return nil }
        var parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        while parts.last?.isEmpty == true { parts.removeLast() }
        // Reject "//host", "a//b", "." and ".." instead of normalizing them.
        guard let last = parts.last, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { return nil }
        // APFS is usually case-insensitive, so "/users/NAME" is still home.
        var own = home.path
        while own.count > 1, own.hasSuffix("/") { own.removeLast() }
        if ("/" + parts.joined(separator: "/")).caseInsensitiveCompare(own) == .orderedSame { return homeName }
        let name = String(last)
        return isDisplayable(name) ? name : nil
    }

    /// Visible text only. Format characters include bidi overrides and zero-width spaces.
    /// Joiners (U+200C, U+200D) stay allowed for emoji sequences and Persian names.
    static func isDisplayable(_ name: String) -> Bool {
        let hidden: [Unicode.GeneralCategory] = [.control, .format, .lineSeparator, .paragraphSeparator, .unassigned]
        return name.unicodeScalars.count <= maxLength && name != "." && name != ".." && !name.contains("/")
            && !name.allSatisfy(\.isWhitespace)
            && !name.unicodeScalars.contains {
                hidden.contains($0.properties.generalCategory) && !(0x200C...0x200D).contains($0.value)
            }
    }
}
