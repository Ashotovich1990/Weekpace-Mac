import AppKit
import Combine
import Testing
import WeekpaceCore
@testable import WeekpaceUI

private let now = Date(timeIntervalSince1970: 1_797_109_200)
/// A plan with a weekly limit that resets in `hoursLeft`. Without `used` the limit is unknown.
private func report(_ provider: Provider, used: Double?, hoursLeft: Double = 84, issue: LimitIssue? = nil) -> Report {
    let origin: Origin = switch provider {
    case .codex: .codexCLI
    case .claude: .claudeCLI
    case .gemini: .geminiCLI
    }
    let reading = used.map { Reading(origin, now, Meter("Weekly", $0, now.addingTimeInterval(hoursLeft * 3600))) }
    return Report(provider, now: now, live: reading, issue: issue)
}
/// The README sample: Codex 67% with 70% of its week gone, Claude 48% with 81% gone, Gemini 31% with 24% gone.
private let sample = [report(.codex, used: 67, hoursLeft: 51), report(.claude, used: 48, hoursLeft: 32),
                      report(.gemini, used: 31, hoursLeft: 128)]

@Test func menuBarBarsShowUsageAndWeekElapsedForEachPlan() {
    let bars = MenuBarBars(sample)
    // Rows are measured from the top of the first bar. The image centres them and leaves room for the tick.
    #expect(bars.size == CGSize(width: 28, height: 16) && bars.top == 1.5)
    #expect(bars.rows.map(\.provider) == [.codex, .claude, .gemini])
    #expect(bars.rows.map(\.track) == [CGRect(x: 0, y: 0, width: 28, height: 3), CGRect(x: 0, y: 5, width: 28, height: 3),
                                       CGRect(x: 0, y: 10, width: 28, height: 3)])
    let filled = bars.rows.compactMap(\.fill)
    #expect(filled.map(\.minY) == [0, 5, 10] && filled.allSatisfy { $0.minX == 0 && $0.height == 3 })
    #expect(zip(filled.map(\.width), [18.76, 13.44, 8.68]).allSatisfy { abs($0 - $1) < 0.001 })
    // The tick sits where the week is now, snapped to half a point and one point taller than the bar on each side.
    #expect(bars.rows.compactMap(\.tick) == [CGRect(x: 19, y: -1, width: 1, height: 5), CGRect(x: 22, y: 4, width: 1, height: 5),
                                             CGRect(x: 6, y: 9, width: 1, height: 5)])
    #expect(bars.rows.allSatisfy { !$0.stale })
    // Only Gemini has used more than the share of its week that has passed.
    #expect(bars.rows.map(\.ahead) == [false, false, true])
}

@Test func fewerPlansGetThickerBarsInTheSameWidth() {
    let two = MenuBarBars(Array(sample.prefix(2)))
    #expect(two.size == CGSize(width: 28, height: 14) && two.top == 1.5)
    #expect(two.rows.map(\.track) == [CGRect(x: 0, y: 0, width: 28, height: 4), CGRect(x: 0, y: 7, width: 28, height: 4)])
    let one = MenuBarBars([sample[1]])
    #expect(one.size == CGSize(width: 28, height: 8) && one.top == 1)
    #expect(one.rows.map(\.track) == [CGRect(x: 0, y: 0, width: 28, height: 6)])
    #expect(one.rows.first?.tick == CGRect(x: 22, y: -1, width: 1, height: 8))
    // An even height is centred on whole points in a menu bar of 22 or 24 points.
    #expect([one, two, MenuBarBars(sample)].allSatisfy { $0.size.height.truncatingRemainder(dividingBy: 2) == 0 })
}

@Test func menuBarBarsNeverInventUsage() {
    let unknown = MenuBarBars([report(.codex, used: nil)]).rows[0]
    #expect(unknown.fill == nil && unknown.tick == nil)
    let unused = MenuBarBars([report(.codex, used: 0)]).rows[0]
    #expect(unused.fill == nil && unused.tick != nil)
    // A trace of use stays visible, and a full week fills the bar exactly.
    #expect(MenuBarBars([report(.gemini, used: 0.125)]).rows[0].fill?.width == 2)
    #expect(MenuBarBars([report(.codex, used: 100)]).rows[0].fill?.width == 28)
    let signedOut = MenuBarBars([report(.claude, used: 40, issue: .signedOut)]).rows[0]
    #expect(signedOut.stale && signedOut.fill != nil)
}

@Test func nearEitherEndOfTheWeekTheTickWaitsWhereAFillHasRoomBesideIt() {
    // The tick stays 2.5 points from each end of the bar: the smallest fill and a clear margin fit beside it.
    #expect(MenuBarBars([report(.codex, used: 5, hoursLeft: 167.99)]).rows[0].tick?.minX == 2.5)
    #expect(MenuBarBars([report(.codex, used: 95, hoursLeft: 0.01)]).rows[0].tick?.minX == 24.5)
    #expect(MenuBarBars([report(.codex, used: 95, hoursLeft: 16)]).rows[0].tick?.minX == 24.5)
}

@Test func earlyInTheWeekTheTickStaysPutWhateverIsUsed() {
    // Six hours into a week the tick would sit half a point in, where the smallest fill is.
    let rows = MenuBarBars([report(.codex, used: 1, hoursLeft: 162), report(.claude, used: 7, hoursLeft: 162),
                            report(.gemini, used: 0, hoursLeft: 162)]).rows
    // Plans on the same week show the same tick, so it never moves when a plan's usage passes the week.
    #expect(rows.map { $0.tick?.minX } == [2.5, 2.5, 2.5])
    #expect(rows.map { $0.fill?.width } == [2, 2, nil])
    #expect(rows.map(\.ahead) == [false, true, false])
    // Later in the week the tick is drawn where it belongs.
    let later = MenuBarBars([report(.codex, used: 1, hoursLeft: 140)]).rows[0]
    #expect(later.fill?.width == 2 && later.tick?.minX == 4)
}

@Test func aheadMeansMoreUsedThanTheShareOfTheWeekGone() {
    // 84 of 168 hours left: half the week has passed.
    #expect(!MenuBarBars([report(.codex, used: 50, hoursLeft: 84)]).rows[0].ahead)
    #expect(MenuBarBars([report(.codex, used: 50.01, hoursLeft: 84)]).rows[0].ahead)
    #expect(!MenuBarBars([report(.codex, used: 0, hoursLeft: 167.99)]).rows[0].ahead)
    #expect(!MenuBarBars([report(.codex, used: nil)]).rows[0].ahead)
}

@Test func settingsExplainEachMenuBarStyle() {
    #expect(MenuBarStyle.bars.help([.codex, .claude, .gemini])
        == "Codex · Claude · Gemini, top to bottom. The tick on each bar marks how much of the week has passed.")
    #expect(MenuBarStyle.bars.help([.claude]) == "The tick on the bar marks how much of the week has passed.")
    #expect(MenuBarStyle.numbers.help([.codex, .gemini]) == "Codex · Gemini. Click for the names and reset times.")
    #expect(MenuBarStyle.numbers.help([.claude]) == "Claude. Click for the reset time.")
    #expect(MenuBarStyle.icon.help([.gemini]) == "Click the icon for usage and reset times.")
}

@MainActor private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
    let key = "local.weekpace.menubar." + UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: key))
    defer { preferences.removePersistentDomain(forName: key) }
    try body(preferences)
}

@Test @MainActor func barsAreTheDefaultAndAnEarlierMenuChoiceCarriesOver() throws {
    try withSettings { prefs in
        #expect(Dashboard(preferences: prefs).menuBar == .bars)
        prefs.set(false, forKey: "showNumbers")
        #expect(Dashboard(preferences: prefs).menuBar == .icon)
        prefs.set(true, forKey: "showNumbers")
        let ui = Dashboard(preferences: prefs)
        #expect(ui.menuBar == .numbers)
        ui.menuBar = .bars
        #expect(Dashboard(preferences: prefs).menuBar == .bars)
    }
}

@Test @MainActor func aSavedMenuChoiceCountsAsAnExistingInstall() throws {
    try withSettings { prefs in
        let fresh = Dashboard(preferences: prefs)
        fresh.prepareForLaunch()
        #expect(fresh.isSettingUp)
        fresh.menuBar = .numbers
        let next = Dashboard(preferences: prefs)
        next.prepareForLaunch()
        #expect(!next.isSettingUp && next.menuBar == .numbers)
    }
}

@Test @MainActor func eachMenuBarStyleShowsOnlyItsOwnContent() throws {
    try withSettings { prefs in
        let ui = Dashboard(preferences: prefs)
        ui.board = boardForPreview()
        #expect(ui.menuBarBars?.rows.map(\.provider) == [.codex, .claude, .gemini])
        #expect(ui.menuTitle.isEmpty)
        // The status item redraws when the dashboard announces a change.
        var announced = 0
        let watch = ui.objectWillChange.sink { announced += 1 }
        ui.menuBar = .numbers
        watch.cancel()
        #expect(announced == 1)
        #expect(ui.menuBarBars == nil && ui.menuTitle == ui.board.menuTitle)
        ui.menuBar = .icon
        #expect(ui.menuBarBars == nil && ui.menuTitle.isEmpty)
        // With no plan to draw, the icon stays. An image with no bars would leave a blank item.
        ui.menuBar = .bars
        ui.board = Board(now: now, data: nil, live: [:], selected: [])
        #expect(ui.board.reports.isEmpty && ui.menuBarBars == nil)
    }
}

@Test @MainActor func firstLaunchShowsTheIconUntilProvidersAreChosen() throws {
    try withSettings { prefs in
        let ui = Dashboard(preferences: prefs)
        ui.prepareForLaunch()
        #expect(ui.isSettingUp && ui.menuBarBars == nil)
        ui.setProviders([.codex, .gemini])
        let rows = try #require(ui.menuBarBars?.rows)
        #expect(rows.map(\.provider) == [.codex, .gemini])
        #expect(rows.allSatisfy { $0.fill == nil && $0.tick == nil })
    }
}

/// Renders the image as a view would, four times enlarged, under a light or dark appearance.
@MainActor private func render(_ image: NSImage, dark: Bool) throws -> NSBitmapImageRep {
    _ = NSApplication.shared
    let frame = CGRect(x: 0, y: 0, width: image.size.width * 4, height: image.size.height * 4)
    let view = NSImageView(frame: frame)
    view.image = image
    view.imageScaling = .scaleAxesIndependently
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    view.frame = frame
    view.displayIfNeeded()
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: frame))
    view.cacheDisplay(in: frame, to: bitmap)
    window.close()
    return bitmap
}
/// Draws the image at its own size into a bitmap with `scale` pixels per point, as a light menu bar on a display of that density would.
@MainActor private func draw(_ image: NSImage, pixelsPerPoint scale: Int) throws -> NSBitmapImageRep {
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(image.size.width) * scale, pixelsHigh: Int(image.size.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = image.size
    let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
    return bitmap
}
/// What one pixel of a light-bar drawing shows: F a fill, T a tick, - the track, a space for nothing, ? an edge between two of them.
private func mark(_ color: NSColor?) -> Character {
    guard let color else { return "?" }
    let alpha = color.alphaComponent, green = color.greenComponent
    if alpha < 0.05 { return " " }
    if alpha > 0.6 && green > 0.3 { return "F" }
    if alpha > 0.8 && green < 0.1 { return "T" }
    if alpha > 0.1 && alpha < 0.3 && green < 0.1 { return "-" }
    return "?"
}
/// The pixels of one row, read from the left.
private func across(_ bitmap: NSBitmapImageRep, y: Int, from: Int = 0, count: Int) -> String {
    String((from ..< from + count).map { mark(bitmap.colorAt(x: $0, y: y)) })
}
/// The pixels of one column, read from the top.
private func down(_ bitmap: NSBitmapImageRep, x: Int) -> String {
    String((0 ..< bitmap.pixelsHigh).map { mark(bitmap.colorAt(x: x, y: $0)) })
}
/// How far the edge pixels of a filled bar are from one clean layer of fill over the bar, and how many such pixels were found.
private func edgeError(_ filled: NSBitmapImageRep, over empty: NSBitmapImageRep, columns: Range<Int>) -> (worst: CGFloat, count: Int) {
    var worst: CGFloat = 0, count = 0
    for y in 0 ..< empty.pixelsHigh {
        for x in columns {
            // The share of this pixel that lies inside the bar, read from the bar drawn alone at 22%.
            let share = (empty.colorAt(x: x, y: y)?.alphaComponent ?? 0) / 0.22
            guard share > 0.15 && share < 0.9 else { continue }
            let alpha = filled.colorAt(x: x, y: y)?.alphaComponent ?? 0
            worst = max(worst, abs(alpha - (share + 0.22 * share * (1 - share))))
            count += 1
        }
    }
    return (worst, count)
}
/// The colour at a point given in the image's own coordinates, measured from the top left.
private func color(in bitmap: NSBitmapImageRep, x: CGFloat, y: CGFloat, imageWidth: CGFloat) throws -> NSColor {
    let scale = CGFloat(bitmap.pixelsWide) / imageWidth
    // colorAt labels its values as calibrated RGB. They are in the bitmap's own space, which is the display's.
    let raw = try #require(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)))
    var parts = [raw.redComponent, raw.greenComponent, raw.blueComponent, raw.alphaComponent]
    return try #require(NSColor(colorSpace: bitmap.colorSpace, components: &parts, count: 4).usingColorSpace(.sRGB))
}
private func near(_ color: NSColor, _ hex: Int) -> Bool {
    let want = [CGFloat((hex >> 16) & 255), CGFloat((hex >> 8) & 255), CGFloat(hex & 255)].map { $0 / 255 }
    return zip([color.redComponent, color.greenComponent, color.blueComponent], want).allSatisfy { abs($0 - $1) < 0.06 }
}

extension NativeWindowTests {
    @Test func menuBarImageFollowsALightOrDarkMenuBar() throws {
        let bars = MenuBarBars(sample)
        let image = bars.image
        #expect(image.size == bars.size && !image.isTemplate)
        let middle = bars.rows.map { bars.top + $0.track.midY }
        let codexTick = try #require(bars.rows[0].tick), geminiTick = try #require(bars.rows[2].tick)
        // The same image is drawn twice. Its colours are chosen when it is drawn.
        for (dark, codex, claude, gemini) in [(false, 0x0B9E8C, 0xE37B53, 0x5072EA), (true, 0x39C7B0, 0xF3946B, 0x91ABFF)] {
            let bitmap = try render(image, dark: dark)
            #expect(near(try color(in: bitmap, x: 6, y: middle[0], imageWidth: 28), codex))
            #expect(near(try color(in: bitmap, x: 6, y: middle[1], imageWidth: 28), claude))
            #expect(near(try color(in: bitmap, x: 4, y: middle[2], imageWidth: 28), gemini))
            // The tick is as strong as the system's own menu bar icons: white at 90% on a dark bar, black at 85% on a light one.
            let line = try color(in: bitmap, x: codexTick.midX, y: middle[0], imageWidth: 28)
            #expect(abs(line.alphaComponent - (dark ? 0.9 : 0.85)) < 0.02)
            #expect(dark ? line.brightnessComponent > 0.8 : line.brightnessComponent < 0.2)
            // Past the fill only the faint track remains, and nothing is drawn between the bars.
            let track = try color(in: bitmap, x: 26, y: middle[0], imageWidth: 28)
            #expect(track.alphaComponent > 0.1 && track.alphaComponent < 0.4)
            #expect(try color(in: bitmap, x: 12, y: (middle[0] + middle[1]) / 2, imageWidth: 28).alphaComponent < 0.05)
            // Gemini's tick crosses its fill. A clear slot on each side keeps it readable, and the fill goes on behind it.
            #expect(try color(in: bitmap, x: geminiTick.minX - 0.25, y: middle[2], imageWidth: 28).alphaComponent < 0.05)
            #expect(try color(in: bitmap, x: geminiTick.maxX + 0.25, y: middle[2], imageWidth: 28).alphaComponent < 0.05)
            #expect(near(try color(in: bitmap, x: geminiTick.maxX + 1, y: middle[2], imageWidth: 28), gemini))
        }
    }

    @Test func theImageOnAViewFollowsAChangeOfAppearance() throws {
        _ = NSApplication.shared
        let bars = MenuBarBars(sample)
        let frame = CGRect(x: 0, y: 0, width: bars.size.width * 4, height: bars.size.height * 4)
        let view = NSImageView(frame: frame)
        view.image = bars.image
        view.imageScaling = .scaleAxesIndependently
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        let tick = try #require(bars.rows[0].tick)
        let middle = bars.top + bars.rows[0].track.midY
        // The image stays on the view while the bar turns from light to dark and back, as it does at dusk and dawn.
        for dark in [false, true, false] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.needsDisplay = true
            view.displayIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: frame))
            view.cacheDisplay(in: frame, to: bitmap)
            let line = try color(in: bitmap, x: tick.midX, y: middle, imageWidth: 28)
            #expect(dark ? line.brightnessComponent > 0.8 : line.brightnessComponent < 0.2)
            #expect(near(try color(in: bitmap, x: 6, y: middle, imageWidth: 28), dark ? 0x39C7B0 : 0x0B9E8C))
        }
    }

    @Test func theTickStaysSharpOnDisplaysOfEitherDensity() throws {
        // With 120 of 168 hours gone the tick belongs on a half point, which one pixel per point cannot show.
        let bars = MenuBarBars([report(.codex, used: 90, hoursLeft: 48)])
        #expect(bars.rows[0].tick?.minX == 19.5)
        // One point of ink at full strength on whole pixels, one clear pixel on each side, and the fill on both sides.
        #expect(across(try draw(bars.image, pixelsPerPoint: 1), y: 4, from: 18, count: 5) == "F T F")
        #expect(across(try draw(bars.image, pixelsPerPoint: 2), y: 8, from: 36, count: 7) == "FF TT F")
    }

    @Test func barsSitOnWholePixelsAtEitherDensity() throws {
        // Read down one column through the three fills. No row of pixels is shared between a bar and a gap.
        let three = MenuBarBars(sample).image
        #expect(down(try draw(three, pixelsPerPoint: 1), x: 4) == "  FFF  FFF  FFF ")
        #expect(down(try draw(three, pixelsPerPoint: 2), x: 8) == "   FFFFFF    FFFFFF    FFFFFF   ")
        let two = MenuBarBars(Array(sample.prefix(2))).image
        #expect(down(try draw(two, pixelsPerPoint: 1), x: 4) == "  FFFF   FFFF ")
        #expect(down(try draw(two, pixelsPerPoint: 2), x: 8) == "   FFFFFFFF      FFFFFFFF   ")
    }

    @Test func earlyInTheWeekAFillShowsOnItsTrueSideOfTheTick() throws {
        // Behind the week: the fill, a clear pixel, the tick, a clear pixel, then the empty track.
        let behind = MenuBarBars([report(.codex, used: 1, hoursLeft: 162)]).image
        #expect(across(try draw(behind, pixelsPerPoint: 1), y: 4, count: 7) == "FF T --")
        #expect(across(try draw(behind, pixelsPerPoint: 2), y: 8, count: 10) == "FFFF TT --")
        // Ahead of the week: the same, and then a point of fill past the tick.
        let ahead = MenuBarBars([report(.codex, used: 7, hoursLeft: 162)]).image
        #expect(across(try draw(ahead, pixelsPerPoint: 1), y: 4, count: 8) == "FF T F--")
        #expect(across(try draw(ahead, pixelsPerPoint: 2), y: 8, count: 12) == "FFFF TT FF--")
    }

    @Test func aFillAheadOfTheWeekAlwaysShowsPastItsTick() throws {
        // Half the week has passed. One point ahead, the fill shows past the tick, solid from the top of the bar to the bottom.
        let ahead = MenuBarBars([report(.claude, used: 51, hoursLeft: 84)]).image
        #expect(across(try draw(ahead, pixelsPerPoint: 2), y: 8, from: 24, count: 10) == "FF TT FF--")
        #expect(across(try draw(ahead, pixelsPerPoint: 1), y: 4, from: 12, count: 6) == "F T F-")
        #expect(down(try draw(ahead, pixelsPerPoint: 1), x: 16) == " FFFFFF ")
        #expect(down(try draw(ahead, pixelsPerPoint: 2), x: 30) == "  FFFFFFFFFFFF  ")
        // Nine points ahead on a display with one pixel per point.
        #expect(across(try draw(MenuBarBars([report(.claude, used: 59, hoursLeft: 84)]).image, pixelsPerPoint: 1),
                       y: 4, from: 12, count: 6) == "F T F-")
        // One point behind, nothing shows past the tick.
        let behind = MenuBarBars([report(.claude, used: 49, hoursLeft: 84)]).image
        #expect(across(try draw(behind, pixelsPerPoint: 2), y: 8, from: 24, count: 10) == "FF TT ----")
        #expect(across(try draw(behind, pixelsPerPoint: 1), y: 4, from: 12, count: 6) == "F T --")
    }

    @Test func lateInTheWeekAFillShowsOnItsTrueSideOfTheTick() throws {
        // The last minute of a week. A plan at its limit runs past the tick to the end of the bar.
        let full = MenuBarBars([report(.codex, used: 100, hoursLeft: 0.01)]).image
        #expect(across(try draw(full, pixelsPerPoint: 2), y: 8, from: 46, count: 10) == "FF TT FFFF")
        // On a display with one pixel per point the tick is not snapped nearer the end, so two columns of fill show past it.
        #expect(across(try draw(full, pixelsPerPoint: 1), y: 4, from: 22, count: 6) == "F T FF")
        // A plan just behind the week stops at the tick.
        let behind = MenuBarBars([report(.codex, used: 98, hoursLeft: 0.01)]).image
        #expect(across(try draw(behind, pixelsPerPoint: 2), y: 8, from: 46, count: 10) == "FF TT ----")
        #expect(across(try draw(behind, pixelsPerPoint: 1), y: 4, from: 22, count: 6) == "F T --")
        // 12 hours before Claude resets, at its limit or 4 points behind, with three plans on a display with one pixel per point.
        func claude(_ used: Double) throws -> String {
            let bars = MenuBarBars([report(.codex, used: 50, hoursLeft: 11.76), report(.claude, used: used, hoursLeft: 11.76),
                                    report(.gemini, used: 50, hoursLeft: 11.76)])
            return across(try draw(bars.image, pixelsPerPoint: 1), y: 8, from: 22, count: 6)
        }
        #expect(try claude(100) == "F T FF")
        #expect(try claude(89.3) == "F T --")
    }

    @Test func aSmallFillStaysInsideTheBar() throws {
        // A fill narrower than the bar is tall must not show outside the bar's rounded end.
        let empty = try draw(MenuBarBars([report(.claude, used: 0)]).image, pixelsPerPoint: 4)
        let small = try draw(MenuBarBars([report(.claude, used: 0.125)]).image, pixelsPerPoint: 4)
        var outside = 0
        for y in 0 ..< empty.pixelsHigh {
            for x in 0 ..< 24 where (empty.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.01 {
                if (small.colorAt(x: x, y: y)?.alphaComponent ?? 1) >= 0.01 { outside += 1 }
            }
        }
        #expect(outside == 0)
        #expect(across(small, y: 16, count: 6).contains("F"))
    }

    @Test func theRoundEndsOfAFillAreAsSmoothAsTheBar() throws {
        // A fill starts on the bar's own rounded edge. Each pixel on that edge is covered once, so the end is not thinned.
        // Codex's fill stops at its tick, Claude's stops short of it and Gemini's passes it.
        let unused = [report(.codex, used: 0, hoursLeft: 51), report(.claude, used: 0, hoursLeft: 32),
                      report(.gemini, used: 0, hoursLeft: 128)]
        let three = edgeError(try draw(MenuBarBars(sample).image, pixelsPerPoint: 2),
                              over: try draw(MenuBarBars(unused).image, pixelsPerPoint: 2), columns: 0 ..< 3)
        #expect(three.count >= 6 && three.worst < 0.04, "\(three)")
        // A full bar also ends on the bar's other rounded edge.
        let full = try draw(MenuBarBars([report(.claude, used: 100)]).image, pixelsPerPoint: 2)
        let empty = try draw(MenuBarBars([report(.claude, used: 0)]).image, pixelsPerPoint: 2)
        let start = edgeError(full, over: empty, columns: 0 ..< 6), end = edgeError(full, over: empty, columns: 50 ..< 56)
        #expect(start.count >= 6 && start.worst < 0.04, "\(start)")
        #expect(end.count >= 6 && end.worst < 0.04, "\(end)")
        // Late in the week the first point past the tick lies in the bar's round end. It still gets one coat.
        let late = edgeError(try draw(MenuBarBars([report(.claude, used: 100, hoursLeft: 4)]).image, pixelsPerPoint: 2),
                             over: try draw(MenuBarBars([report(.claude, used: 0, hoursLeft: 4)]).image, pixelsPerPoint: 2),
                             columns: 50 ..< 56)
        #expect(late.count >= 6 && late.worst < 0.04, "\(late)")
    }

    @Test func aFillThatReachesTheTickStopsSquare() throws {
        // Codex's fill ends inside the slot of its tick. Up to the slot the bar is all fill, top row and bottom row.
        let bitmap = try draw(MenuBarBars(sample).image, pixelsPerPoint: 2)
        for y in [3, 8] {
            #expect((bitmap.colorAt(x: 36, y: y)?.alphaComponent ?? 0) > 0.97, "row \(y)")
            #expect(mark(bitmap.colorAt(x: 36, y: y)) == "F" && mark(bitmap.colorAt(x: 37, y: y)) == " ", "row \(y)")
        }
    }

    @Test func aLastKnownReadingIsDrawnFaded() throws {
        // Fill at 5 points, tick at 13.5 points, track at 20 points, all on the middle row.
        func strengths(_ report: Report) throws -> [CGFloat] {
            let bitmap = try draw(MenuBarBars([report]).image, pixelsPerPoint: 2)
            return [10, 27, 40].map { bitmap.colorAt(x: $0, y: 8)?.alphaComponent ?? -1 }
        }
        func close(_ got: [CGFloat], _ want: [CGFloat]) -> Bool { zip(got, want).allSatisfy { abs($0 - $1) < 0.03 } }
        #expect(close(try strengths(report(.claude, used: 60)), [1, 0.85, 0.22]))
        // The whole row fades, so a last known reading shows even when nothing is used.
        #expect(close(try strengths(report(.claude, used: 60, issue: .signedOut)), [0.45, 0.383, 0.099]))
        #expect(close(try strengths(report(.claude, used: 0)), [0.22, 0.85, 0.22]))
        #expect(close(try strengths(report(.claude, used: 0, issue: .signedOut)), [0.099, 0.383, 0.099]))
    }

    @Test func statusItemShowsBarsNumbersOrTheIcon() throws {
        _ = NSApplication.shared
        let key = "local.weekpace.menubar." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        ui.board = boardForPreview()
        let app = WeekpaceController(ui: ui)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)

        app.show(in: button)
        #expect(button.image?.size == CGSize(width: 28, height: 16) && button.image?.isTemplate == false)
        #expect(button.title.isEmpty && button.imagePosition == .imageOnly)
        #expect(button.toolTip?.contains("Claude  43% used") == true)
        #expect(button.accessibilityLabel()?.hasPrefix("Weekpace. Codex") == true)
        let drawn = button.image
        app.show(in: button)
        #expect(button.image === drawn, "An unchanged reading keeps the same image")
        // The button centres the image on whole points.
        let placed = try #require((button.cell as? NSButtonCell)?.imageRect(forBounds: button.bounds))
        #expect(placed.minX == placed.minX.rounded() && placed.minY == placed.minY.rounded())
        // The menu bar is light or dark with the desktop picture. When it changes, the image stays on the button, and AppKit
        // marks the button and draws it again on the next turn of the run loop. Rendering the layer below then draws the
        // button once more, with its current appearance, to show what that drawing looks like.
        let bars = MenuBarBars(ui.board.reports)
        let tick = try #require(bars.rows[1].tick)
        func settle() {
            let deadline = Date().addingTimeInterval(2)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            while (button.layer == nil || button.layer?.needsDisplay() == true) && Date() < deadline
        }
        button.appearance = NSAppearance(named: .vibrantLight)
        settle()
        try #require(button.layer?.needsDisplay() == false, "AppKit drew the status item")
        for name in [NSAppearance.Name.vibrantDark, .vibrantLight, .vibrantDark] {
            button.appearance = NSAppearance(named: name)
            #expect(button.layer?.needsDisplay() == true, "\(name.rawValue)")
            settle()
            // AppKit has drawn the button again for the new appearance.
            try #require(button.layer?.needsDisplay() == false, "AppKit drew the status item: \(name.rawValue)")
            let layer = try #require(button.layer)
            let scale = layer.contentsScale
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(
                data: nil, width: Int(button.bounds.width * scale), height: Int(button.bounds.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // The bitmap is read from the top, like the button.
            context.translateBy(x: 0, y: CGFloat(context.height))
            context.scaleBy(x: scale, y: -scale)
            layer.render(in: context)
            let shown = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            let top = (bars.top * scale).rounded() / scale
            let dark = name == .vibrantDark
            let line = try color(in: shown, x: placed.minX + tick.midX, y: placed.minY + top + tick.midY, imageWidth: button.bounds.width)
            #expect(abs(line.alphaComponent - (dark ? 0.9 : 0.85)) < 0.02, "\(name.rawValue)")
            #expect(dark ? line.brightnessComponent > 0.8 : line.brightnessComponent < 0.2, "\(name.rawValue)")
            // Codex's bar is the top one. Its 1% shows as the smallest fill, in Codex's colour for this bar.
            let codex = try color(in: shown, x: placed.minX + 1.25, y: placed.minY + top + bars.rows[0].track.midY, imageWidth: button.bounds.width)
            #expect(near(codex, dark ? 0x39C7B0 : 0x0B9E8C), "\(name.rawValue)")
            #expect(button.image === drawn)
        }
        button.appearance = nil

        ui.menuBar = .numbers
        app.show(in: button)
        #expect(button.image?.isTemplate == true && button.imagePosition == .imageLeading)
        #expect(button.title == ui.board.menuTitle)

        ui.menuBar = .icon
        app.show(in: button)
        #expect(button.image?.isTemplate == true && button.imagePosition == .imageOnly && button.title.isEmpty)

        ui.menuBar = .bars
        app.show(in: button)
        #expect(button.image?.isTemplate == false && button.image?.size.width == 28)
    }

    @Test func statusItemShowsThePlainIconUntilProvidersAreChosen() throws {
        _ = NSApplication.shared
        let key = "local.weekpace.menubar." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        ui.prepareForLaunch()
        #expect(ui.isSettingUp)
        let app = WeekpaceController(ui: ui)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)
        // Whatever the style, setup shows the icon alone and says what to do.
        for style in [MenuBarStyle.bars, .numbers, .icon, .bars] {
            ui.menuBar = style
            app.show(in: button)
            #expect(button.image?.isTemplate == true && button.imagePosition == .imageOnly && button.title.isEmpty)
            #expect(button.toolTip == "Weekpace · Choose providers")
            #expect(button.accessibilityLabel() == "Weekpace · Choose providers")
        }
        ui.setProviders([.codex])
        app.show(in: button)
        #expect(button.image?.isTemplate == false && button.image?.size == CGSize(width: 28, height: 8))
        #expect(button.toolTip == "Codex  Limit unavailable")
    }
}
