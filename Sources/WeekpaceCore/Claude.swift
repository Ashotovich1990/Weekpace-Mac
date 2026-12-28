import Foundation

private extension String {
    func captures(_ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map { i in
            guard let range = Range(match.range(at: i), in: self) else { return "" }
            return String(self[range])
        }
    }
}

public enum Claude {
    static func canSubmitUsage(_ screen: String) -> Bool {
        screen.split(separator: "\n").contains {
            String($0).captures(#"^\s*[❯>]\s*/usage\s+(?:Show|View)\b.*(?:usage|limit|cost)"#) != nil
        }
    }

    public static func parse(_ screen: String, now: Date) -> Reading? {
        guard screen.captures(#"Refreshing\s+usage|Loading\s+usage|(?:couldn.t|failed to)\s+load\s+usage"#) == nil else { return nil }
        let lines = screen.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var week: Meter?
        var extras: [Meter] = []
        var seen = Set<String>()
        // Claude can append “· Up to 2x” to a limit heading. The percentage already reflects the allowance.
        let heading = #"^Current\s+(week|session)(?:\s*\(([^)]+)\))?(?:\s*[·•]\s*(?:up\s+to\s+)?\d+(?:\.\d+)?[x×])?\s*$"#
        for (index, line) in lines.enumerated() {
            guard let header = line.captures(heading) else { continue }
            let session = header[1].lowercased() == "session"
            let suffix = header[2].trimmingCharacters(in: .whitespaces)
            let all = !session && (suffix.isEmpty || suffix.lowercased() == "all models")
            let label = session ? "5-hour" : (all ? "All models" : String(suffix.prefix(36)))
            guard seen.insert(label.lowercased()).inserted else { return nil }
            let duration: TimeInterval = session ? 18000 : 604800
            var used: Double?
            var meter: Meter?
            var startsOnUse = false
            var resetDisplayed = false
            for detail in lines.dropFirst(index+1).prefix(4) {
                if detail.lowercased().hasPrefix("current ") { break }
                if detail.captures(#"\bstarts (?:when a message is sent|with your first message|when you send (?:a|your first) message)\b"#) != nil {
                    startsOnUse = true
                }
                // Ignore unrelated tips below a completed meter, but a start-on-use
                // marker cannot coexist with a reset time in the same section.
                if meter != nil { continue }
                if detail.captures(#"\bresets?\b"#) != nil { resetDisplayed = true }
                if let pct = detail.captures(#"(\d+(?:\.\d+)?)\s*%\s*(used|remaining|left)\b"#),
                   let value = Double(pct[1]) {
                    guard used == nil, (0...100).contains(value), detail.filter({ $0 == "%" }).count == 1 else { return nil }
                    used = pct[2].lowercased() == "used" ? value : 100 - value
                } else if detail.contains("%") {
                    return nil
                }
                guard let used, let reset = resetTime(detail, now: now, duration: duration) else { continue }
                meter = Meter(label, used, reset, seconds: duration)
            }
            // An unused session or model can have no running clock. Omit it without
            // synthesizing a reset. An active or partially rendered limit must still fail.
            if startsOnUse && (resetDisplayed || (used ?? 0) != 0) { return nil }
            if !all && !resetDisplayed && (used == 0 || startsOnUse) { continue }
            guard let meter else { return nil }
            if all {
                week = meter
            } else {
                extras.append(meter)
            }
        }
        guard week != nil || !extras.isEmpty else { return nil }
        return Reading(.claudeCLI, now, week, extras: extras)
    }

    private static func resetTime(_ line: String, now: Date, duration: TimeInterval) -> Date? {
        // Claude adds the year to the date when the next reset falls in a different one.
        let pattern = #"^Resets?\s+(?:(?:on\s+)?([a-z]{3,9})(?:\s+(\d{1,2})(?=[,\s])(?:,?\s+(\d{4})(?=[,\s]))?)?,?\s+)?(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:\(([^)]+)\))?(?:\s*[·•].*)?$"#
        guard let parts = line.captures(pattern), var hour = Int(parts[4]),
              let minute = Int(parts[5].isEmpty ? "0" : parts[5]), minute < 60 else { return nil }
        if !parts[6].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (parts[6].lowercased() == "pm" ? 12 : 0)
        } else if hour > 23 || parts[5].isEmpty { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        if parts[7].isEmpty { cal.timeZone = .current }
        else if let zone = TimeZone(identifier: parts[7]) ?? TimeZone(abbreviation: parts[7]) { cal.timeZone = zone }
        else { return nil }
        let dateLabel = parts[1].lowercased()
        let word = dateLabel.prefix(3)
        let day = Int(parts[2])
        let year = Int(parts[3])
        // Resolve an omitted year or weekday against the small set of valid future dates.
        for offset in 0...8 {
            guard let date = cal.date(byAdding: .day, value: offset, to: now) else { continue }
            if dateLabel == "today" || (word.isEmpty && duration > 86400) {
                guard offset == 0 else { continue }
            } else if dateLabel == "tomorrow" {
                guard offset == 1 else { continue }
            } else if let day {
                guard cal.shortMonthSymbols[cal.component(.month, from: date)-1].lowercased() == word,
                      cal.component(.day, from: date) == day,
                      year == nil || cal.component(.year, from: date) == year else { continue }
            } else if !word.isEmpty {
                guard cal.shortWeekdaySymbols[cal.component(.weekday, from: date)-1].lowercased() == word else { continue }
            }
            // A repeated wall time has two distinct instants. Choose the first still
            // ahead, and reject wall times skipped entirely by the spring clock change.
            for policy in [Calendar.RepeatedTimePolicy.first, .last] {
                guard let reset = cal.date(bySettingHour: hour, minute: minute, second: 0, of: date,
                                           matchingPolicy: .strict, repeatedTimePolicy: policy),
                      cal.isDate(reset, inSameDayAs: date),
                      reset > now, reset.timeIntervalSince(now) <= duration else { continue }
                return reset
            }
        }
        return nil
    }
}
