import AppKit
import SwiftUI
import Testing
import WeekpaceCore
@testable import WeekpaceUI

@Test func barsUseACommonScaleAndHandleNoActivity() {
    let scale = ChartScale([0, 123_200_000, 14_000])
    #expect(scale.top >= 123_200_000 && scale.top <= 200_000_000)
    #expect(scale.height(200, in: 150) > 0)
    #expect(abs(scale.height(4_000_000, in: 150) - 2*scale.height(2_000_000, in: 150)) < 0.001)
    #expect(ChartScale([]).top > 0)
    #expect(ChartScale([0]).height(0, in: 150) == 0)
}
@Test func hoverMatchesCorrectBarAtBothEdges() {
    #expect(ChartScale.slot(at: 0, width: 700, count: 7) == 0)
    #expect(ChartScale.slot(at: 599.8, width: 700, count: 7) == 5)
    #expect(ChartScale.slot(at: 700, width: 700, count: 7) == 6)
    #expect(ChartScale.slot(at: -2, width: 700, count: 7) == nil)
    #expect(ChartScale.slot(at: 50, width: 0, count: 7) == nil)
}

@MainActor private func capture<Content: View>(_ content: Content, name: String, size: CGSize, dark: Bool = false) throws {
    _ = NSApplication.shared
    let frame = CGRect(origin: .zero, size: size)
    let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light))
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.frame = frame
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: frame))
    host.cacheDisplay(in: frame, to: bitmap)
    var bins = Set<Int>()
    for x in stride(from: 2, to: bitmap.pixelsWide, by: 8) {
        for y in stride(from: 2, to: bitmap.pixelsHigh, by: 8) {
            if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                bins.insert(Int((color.redComponent + color.greenComponent + color.blueComponent)*12))
            }
        }
    }
    #expect(bins.count > 8, "The \(name) surface rendered without visible controls")
    if let path = ProcessInfo.processInfo.environment["WEEKPACE_SCREENSHOTS"] {
        let dest = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
        try bitmap.representation(using: .png, properties: [:])?.write(to: dest)
    }
    window.close()
}
extension NativeWindowTests {
    @Test func dashboardPreview() throws {
        let key = "local.weekpace.surfaces." + UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        try capture(Welcome(ui: ui, installed: [.codex, .claude]), name: "Welcome", size: CGSize(width: 836, height: 698))
        try capture(Welcome(ui: ui, installed: []), name: "WelcomeDark", size: CGSize(width: 836, height: 698), dark: true)
        ui.board = boardForPreview()
        try capture(Overview(ui: ui), name: "Overview", size: CGSize(width: 960, height: 774))
        ui.board = publicPreview()
        try capture(Overview(ui: ui), name: "Dashboard", size: CGSize(width: 960, height: 774))
        try capture(Overview(ui: ui), name: "DashboardDark", size: CGSize(width: 960, height: 774), dark: true)
        try capture(QuickView(ui: ui, open: {}), name: "Menu", size: QuickView.size(for: 3))
        try capture(MenuBarFigure(reports: ui.board.reports), name: "MenuBar", size: MenuBarFigure.size)
        try capture(MenuBarFigure(reports: ui.board.reports), name: "MenuBarDark", size: MenuBarFigure.size, dark: true)
        ui.board = publicPreview(selected: [.codex, .claude])
        try capture(Overview(ui: ui), name: "TwoProviders", size: CGSize(width: 836, height: 698))
        try capture(QuickView(ui: ui, open: {}), name: "TwoQuick", size: QuickView.size(for: 2))
        ui.board = boardForPreview()
        ui.range = 28
        try capture(Overview(ui: ui), name: "Compact", size: CGSize(width: 836, height: 698), dark: true)
        try capture(QuickView(ui: ui, open: {}), name: "Quick", size: QuickView.size(for: 3))
        try capture(SheetView(ui: ui, sheet: .details(.gemini)), name: "Gemini", size: CGSize(width: 516, height: 620))
        try capture(SheetView(ui: ui, sheet: .details(.claude)), name: "Details", size: CGSize(width: 516, height: 620))
        try capture(SheetView(ui: ui, sheet: .details(.claude), showingActivity: true),
                    name: "Folders", size: CGSize(width: 516, height: 620))
        try capture(SheetView(ui: ui, sheet: .details(.codex), showingActivity: true),
                    name: "FoldersDark", size: CGSize(width: 516, height: 620), dark: true)
        try capture(SheetView(ui: ui, sheet: .preferences), name: "Settings", size: CGSize(width: 516, height: 620))
        let time = ui.board.now
        let close = Reading(.geminiCLI, time, Meter("Weekly", 99.998, time.addingTimeInterval(100000)),
                            extras: [Meter("5-hour", 99.999, time.addingTimeInterval(1800), seconds: 18000)])
        var scan = ScanResult()
        scan.ledger = Ledger([Request(.gemini, time, "Gemini", Tokens(reads: 937_500_000))])
        ui.board = Board(now: time, data: scan, live: [.gemini: close],
                         issues: [.codex: .unavailable, .claude: .signedOut])
        try capture(Overview(ui: ui), name: "AlmostFull", size: CGSize(width: 836, height: 698))
        let low = Reading(.geminiCLI, time, Meter("Weekly", 59.8, time.addingTimeInterval(250000)),
                          extras: [Meter("5-hour", 99.4545, time.addingTimeInterval(7200), seconds: 18000)])
        ui.board = Board(now: time, data: scan, live: [.gemini: low])
        try capture(Overview(ui: ui), name: "SessionWarning", size: CGSize(width: 836, height: 698))
        try capture(QuickView(ui: ui, open: {}), name: "SessionMenu", size: QuickView.size(for: 3))
        let weekly = Meter("Weekly", 12, time.addingTimeInterval(594000))
        let prior = Reading(.codexCLI, time.addingTimeInterval(-3600), Meter("Weekly", 64, weekly.reset))
        let old = Board(now: prior.observed, data: scan, live: [.codex: prior])
        ui.board = Board(now: time, data: scan, live: [.codex: Reading(.codexCLI, time, weekly)],
                         recent: old.recent, selected: [.codex])
        try capture(Overview(ui: ui), name: "OneProvider", size: CGSize(width: 836, height: 698))
        try capture(QuickView(ui: ui, open: {}), name: "OneQuick", size: QuickView.size(for: 1))
        try capture(SheetView(ui: ui, sheet: .details(.codex)), name: "ReadingChange", size: CGSize(width: 516, height: 620))
        var past = WeekHistory()
        let now = Date()
        for n in (0..<2).reversed() {
            let reset = now.addingTimeInterval(-Double(n) * 604800 - 1800)
            let observed = reset.addingTimeInterval(n == 0 ? -900 : -86400)
            let reading = Reading(.claudeCLI, observed, Meter("All models", n == 0 ? 98 : 42, reset),
                                  extras: [Meter("Fable", n == 0 ? 100 : 69, reset)])
            past.update([Report(.claude, now: observed, live: reading)], now: observed)
        }
        prefs.set(true, forKey: "keepWeeks")
        let saved: Data = try #require(past.data)
        prefs.set(saved, forKey: "weeklyChecks")
        let optedIn = Dashboard(preferences: prefs)
        try capture(SheetView(ui: optedIn, sheet: .details(.claude), showingActivity: true),
                    name: "WeeklyChecks", size: CGSize(width: 516, height: 620))
        try capture(SheetView(ui: optedIn, sheet: .details(.codex), showingActivity: true),
                    name: "NoWeeks", size: CGSize(width: 516, height: 620), dark: true)
        let initial = pacePreview(57, minutes: 0)
        ui.board = pacePreview(60, minutes: 81, previous: initial)
        try capture(SheetView(ui: ui, sheet: .details(.claude)), name: "Recent", size: CGSize(width: 516, height: 620))
        try capture(Overview(ui: ui), name: "FinalDay", size: CGSize(width: 836, height: 698), dark: true)
        ui.board = pacePreview(57, minutes: 81, previous: initial)
        try capture(SheetView(ui: ui, sheet: .details(.claude)), name: "NoChange",
                    size: CGSize(width: 516, height: 620), dark: true)
        ui.board = Board(now: Date(), data: ScanResult(), live: [:], issues: [.codex: .signedOut, .claude: .noTrustedFolder])
        try capture(SheetView(ui: ui, sheet: .details(.claude), showingActivity: true),
                    name: "EmptyHistory", size: CGSize(width: 516, height: 620))
        try capture(Overview(ui: ui), name: "Offline", size: CGSize(width: 836, height: 698))
    }
}
/// README figure: the menu bar image enlarged eight times, with each plan named beside its bar.
private struct MenuBarFigure: View {
    static let size = CGSize(width: 520, height: 172)
    let reports: [Report]
    var body: some View {
        let bars = MenuBarBars(reports)
        HStack(alignment: .top, spacing: 20) {
            Image(nsImage: bars.image).resizable().interpolation(.high)
                .frame(width: bars.size.width * 8, height: bars.size.height * 8)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(reports) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.provider.rawValue).font(.system(size: 15, weight: .semibold))
                        if let meter = r.weekly, let pace = r.pace {
                            Text("\(Int(meter.used.rounded()))% used · \(Int(pace.expected.rounded()))% of the week gone")
                                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                        }
                    }.frame(height: 40)
                }
            }
            // Each name sits beside its bar: the bars begin a little below the top of the image.
            .padding(.top, (bars.top - 1) * 8)
        }
        .padding(22).frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .foregroundStyle(Color.ink).background(Color.panel)
    }
}
// All values in release screenshots are examples. Never render real sessions or preferences here.
private func publicPreview(selected: Set<Provider> = Set(Provider.allCases)) -> Board {
    let time = Date(timeIntervalSince1970: 1_797_109_200)
    func after(_ hours: Double) -> Date { time.addingTimeInterval(hours * 3600) }
    let live: [Provider: Reading] = [
        .codex: Reading(.codexCLI, time, Meter("Weekly", 67, after(51)),
                        extras: [Meter("5-hour", 38, after(2.5), seconds: 18000)]),
        .claude: Reading(.claudeCLI, time, Meter("All models", 48, after(32)),
                         extras: [Meter("Fable", 72, after(32)), Meter("5-hour", 20, after(3), seconds: 18000)]),
        .gemini: Reading(.geminiCLI, time, Meter("Weekly", 31, after(128)),
                         extras: [Meter("5-hour", 14, after(4), seconds: 18000)])
    ]
    let series: [(Provider, String, [Int])] = [
        (.codex, "Codex", [12, 23, 18, 33, 15, 29, 20]),
        (.claude, "Claude", [20, 12, 32, 14, 21, 30, 15]),
        (.gemini, "Gemini", [6, 15, 9, 21, 6, 14, 10])
    ]
    var calls: [Request] = []
    for (provider, model, totals) in series {
        for (day, n) in totals.enumerated() {
            let t = after(Double(day - 6) * 24)
            let tokens = Tokens(input: n * 170000, reads: n * 770000, output: n * 60000)
            calls.append(Request(provider, t, model, tokens, folder: ["Atlas", "Workbench", "Studio"][day % 3]))
        }
    }
    var scan = ScanResult()
    scan.ledger = Ledger(calls)
    return Board(now: time, data: scan, live: live, selected: selected)
}
