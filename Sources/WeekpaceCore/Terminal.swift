import Foundation
import Darwin

/// Reconstruct the visible screen. Claude Code often overwrites a single digit
/// of the previous (cached) percentage when a fresh limit arrives.
struct TerminalScreen {
    static let rows = 60, columns = 135
    static func render(_ bytes: Data) -> String {
        let blank: UnicodeScalar = " "
        let empty = [UnicodeScalar](repeating: blank, count: columns)
        var grid = [[UnicodeScalar]](repeating: empty, count: rows)
        var x = 0, y = 0
        var codes = ""
        enum State { case normal, escape, csi, osc, escapeInOSC }
        var mode = State.normal
        func stepDown() {
            if y < rows - 1 { y += 1 }
            else { grid.removeFirst(); grid.append(empty) }
        }
        for ch in String(decoding: bytes, as: UTF8.self).unicodeScalars {
            switch mode {
            case .normal:
                switch ch.value {
                case 27: mode = .escape
                case 13: x = 0
                case 10: stepDown()
                case 8: x = max(x - 1, 0)
                case 9: x = min((x / 8 + 1) * 8, columns - 1)
                case 0..<32,127: continue
                default:
                    if x == columns { stepDown(); x = 0 }
                    grid[y][x] = ch
                    let width = ch.isASCII ? 1 : max(1, Int(wcwidth(Int32(ch.value))))
                    x = min(columns, x + width)
                }
            case .escape:
                switch ch {
                case "[": mode = .csi; codes = ""
                case "]", "P", "_", "^": mode = .osc
                default: mode = .normal
                }
            case .osc:
                if ch.value == 7 { mode = .normal }
                if ch.value == 27 { mode = .escapeInOSC }
            case .escapeInOSC:
                mode = ch == "\\" ? .normal : .osc
            case .csi:
                guard (64...126).contains(ch.value) else {
                    if codes.count < 48 { codes.unicodeScalars.append(ch) }
                    continue
                }
                mode = .normal
                let parts = codes.split(separator: ";", omittingEmptySubsequences: false)
                let first = min(10000, max(0, parts.first.flatMap { Int($0) } ?? 0))
                let n = max(1, first)
                let col = parts.count > 1 ? min(10000, max(1, Int(parts[1]) ?? 1)) : 1
                switch ch {
                case "A": y = max(0, y-n)
                case "B": y = min(rows-1, y+n)
                case "C": x = min(columns-1, x+n)
                case "D": x = max(0, x-n)
                case "E": y = min(rows-1, y+n); x = 0
                case "F": y = max(0, y-n); x = 0
                case "G", "\u{60}": x = min(columns, n)-1
                case "d": y = min(rows, n)-1
                case "H", "f": y = min(rows, n)-1; x = min(columns, col)-1
                case "K":
                    if first == 2 { grid[y] = empty }
                    else if first == 1 {
                        for i in 0..<min(x+1, columns) { grid[y][i] = blank }
                    } else {
                        for i in x..<columns { grid[y][i] = blank }
                    }
                case "J":
                    if first == 2 || first == 3 { grid = [[UnicodeScalar]](repeating: empty, count: rows) }
                    else if first == 0 {
                        for i in x..<columns { grid[y][i] = blank }
                        for row in (y+1)..<rows { grid[row] = empty }
                    }
                case "X": for i in x..<min(columns, x+n) { grid[y][i] = blank }
                default: break
                }
            }
        }
        return grid.map { String(String.UnicodeScalarView($0)).trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
    }
}
