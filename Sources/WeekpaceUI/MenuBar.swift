import AppKit
import SwiftUI
import WeekpaceCore

/// What the status item shows.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    case bars, numbers, icon
    var id: Self { self }
    var title: String {
        switch self {
        case .bars: "Bars"
        case .numbers: "Numbers"
        case .icon: "Icon only"
        }
    }
    /// The line under the setting. It names the plans in the order the menu bar shows them.
    func help(_ providers: [Provider]) -> String {
        let names = providers.map(\.rawValue).joined(separator: " · ")
        switch self {
        case .bars:
            return providers.count > 1
                ? names + ", top to bottom. The tick on each bar marks how much of the week has passed."
                : "The tick on the bar marks how much of the week has passed."
        case .numbers:
            return names + (providers.count > 1 ? ". Click for the names and reset times." : ". Click for the reset time.")
        case .icon: return "Click the icon for usage and reset times."
        }
    }
}

/// One thin bar per plan for the menu bar, in board order. In points, measured from the top left of the first bar.
struct MenuBarBars: Equatable {
    struct Row: Equatable {
        let provider: Provider
        let track: CGRect
        /// The share used. Nil when no weekly limit is known or nothing is used yet.
        let fill: CGRect?
        /// The share of the week that has passed. Nil when no weekly limit is known.
        let tick: CGRect?
        /// More is used than the share of the week that has passed. The fill then always shows past the tick, and otherwise never does.
        let ahead: Bool
        /// A last known reading is drawn faded.
        let stale: Bool
    }
    static let width: CGFloat = 28
    /// How far the tick stays from either end of the bar: far enough for the smallest fill and a clear margin beside it.
    static let room: CGFloat = 2.5
    let rows: [Row]
    let size: CGSize
    /// The space above the first bar, before it is snapped to whole pixels.
    let top: CGFloat

    init(_ reports: [Report]) {
        let count = reports.count
        // Three plans fit as 3-point bars. Fewer plans get thicker bars in the same width.
        let bar: CGFloat = count >= 3 ? 3 : (count == 2 ? 4 : 6)
        let gap: CGFloat = count >= 3 ? 2 : 3
        let width = Self.width
        // The smallest fill, and how far the tick stays from either end of the bar.
        let trace: CGFloat = 2, room = Self.room
        rows = reports.enumerated().map { index, report in
            let y = CGFloat(index) * (bar + gap)
            let used = report.weekly.map { min(100, $0.used) } ?? 0
            // Centre the 1-point tick on the elapsed share and snap it to half a point. In the first and last hours of a week it waits `room` from the end of the bar.
            let tick = report.pace.map { pace in
                let x = (min(width - 1 - room, max(room, width * pace.expected / 100 - 0.5)) * 2).rounded() / 2
                return CGRect(x: x, y: y - 1, width: 1, height: bar + 2)
            }
            return Row(provider: report.provider, track: CGRect(x: 0, y: y, width: width, height: bar),
                       fill: used > 0 ? CGRect(x: 0, y: y, width: max(trace, width * used / 100), height: bar) : nil,
                       tick: tick, ahead: report.pace.map { used > $0.expected } ?? false, stale: report.stale)
        }
        let content = CGFloat(count) * bar + CGFloat(max(0, count - 1)) * gap
        // An even height is centred on whole points in a menu bar of 22 or 24 points. The tick needs a point above and below.
        let height = ((content + 2) / 2).rounded(.up) * 2
        size = CGSize(width: width, height: height)
        top = (height - content) / 2
    }

    /// Colours and pixel positions are chosen when the image is drawn, so it follows a light or dark menu bar on any display.
    var image: NSImage {
        let rows = rows, top = top
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The strength the system gives its own menu bar icons. Label colours are weaker on a light bar.
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink = dark ? NSColor(white: 1, alpha: 0.9) : NSColor(white: 0, alpha: 0.85)
            // Whole pixels keep every edge sharp where a display has one pixel for each point.
            let pixels = max(1, abs(context.convertToDeviceSpace(CGSize(width: 1, height: 1)).width).rounded())
            // The clear margin on each side of a tick: half a point, or one pixel where that is more.
            let margin = max(0.5, 1 / pixels)
            // How much of a fill ahead of the week shows past the tick at least.
            let peek: CGFloat = 1
            // Leave the caller's drawing state as it was.
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: 0, y: (top * pixels).rounded() / pixels)
            for row in rows {
                // A layer for each row. The slot is cleared from this layer only, never from what lies behind the image.
                context.saveGState()
                context.setAlpha(row.stale ? 0.45 : 1)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                let radius = row.track.height / 2
                let track = NSBezierPath(roundedRect: row.track, xRadius: radius, yRadius: radius)
                ink.withAlphaComponent(0.22).setFill()
                track.fill()
                // The tick on whole pixels, and the slot cleared for it across the bar. Snapping never moves it nearer the right end
                // than it waits, so a fill ahead of the week keeps the same room past it as the smallest fill has before it.
                let last = ((Self.width - 1 - Self.room) * pixels).rounded(.down) / pixels
                let tick = row.tick.map { CGRect(x: min(last, ($0.minX * pixels).rounded() / pixels), y: $0.minY, width: $0.width, height: $0.height) }
                let slot = tick.map { CGRect(x: $0.minX - margin, y: row.track.minY, width: $0.width + 2 * margin, height: row.track.height) }
                if let fill = row.fill {
                    NSColor(row.provider.tint).setFill()
                    // A fill ahead of the week shows past its tick, however small the lead: where the slot would hide it, it goes on further.
                    // Any other fill stops at the slot, also where a tick held back from the end of the bar would let it run past.
                    var end = fill.maxX
                    if let slot { end = row.ahead ? min(row.track.maxX, max(end, slot.maxX + peek)) : min(end, slot.maxX) }
                    context.saveGState()
                    if let slot, end > slot.minX {
                        // The fill reaches the tick. Up to the slot the bar is all fill, and it stops square.
                        context.saveGState()
                        context.clip(to: CGRect(x: 0, y: fill.minY, width: max(0, slot.minX), height: fill.height))
                        track.fill()
                        context.restoreGState()
                        // Past the slot the fill starts square, with its first point solid within the bar's outline. The rest of the fill
                        // starts after that point and goes on to its round end, so no pixel is coated twice.
                        let solid = max(0, min(end, slot.maxX + peek) - slot.maxX)
                        context.saveGState()
                        track.addClip()
                        context.fill(CGRect(x: slot.maxX, y: fill.minY, width: solid, height: fill.height))
                        context.restoreGState()
                        context.clip(to: CGRect(x: slot.maxX + solid, y: fill.minY, width: max(0, row.track.maxX - slot.maxX - solid), height: fill.height))
                    }
                    // The round end. A fill shorter than the bar is tall keeps it and is trimmed to the bar.
                    let width = max(end, row.track.height)
                    if width > end { track.addClip() }
                    NSBezierPath(roundedRect: CGRect(x: end - width, y: fill.minY, width: width, height: fill.height),
                                 xRadius: radius, yRadius: radius).fill()
                    context.restoreGState()
                }
                if let tick, let slot {
                    context.setBlendMode(.clear)
                    context.fill(slot)
                    context.setBlendMode(.normal)
                    ink.setFill()
                    tick.fill()
                }
                context.endTransparencyLayer()
                context.restoreGState()
            }
            return true
        }
        image.accessibilityDescription = "Weekpace"
        return image
    }
}
