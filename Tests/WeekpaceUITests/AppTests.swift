import Testing
import AppKit
import WeekpaceCore
@testable import WeekpaceUI

// All windows share one AppKit event queue. A click in another test dismisses transient popovers.
@Suite(.serialized)
@MainActor
struct NativeWindowTests {
    @Test func closeAndReopenUsesTheSameDashboardWithoutLosingSelection() throws {
        _ = NSApplication.shared
        let key = UUID().uuidString
        let prefs = try #require(UserDefaults(suiteName: key))
        defer { prefs.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: prefs)
        ui.board = boardForPreview()
        ui.range = 14
        let app = WeekpaceController(ui: ui)
        app.configureWindow()
        let window = try #require(app.window)
        #expect(!window.isReleasedWhenClosed)
        #expect(!app.applicationShouldTerminateAfterLastWindowClosed(NSApp))
        #expect(window.contentView != nil)
        #expect(app.popover.contentViewController != nil)
        app.reveal()
        #expect(window.isVisible)
        window.performClose(nil)
        #expect(!window.isVisible)
        app.reveal()
        #expect(window.isVisible)
        #expect(window === app.window)
        #expect(ui.range == 14)
        window.close()
    }
    @Test func appMenuSupportsCommonMacShortcuts() throws {
        _ = NSApplication.shared
        let ui = Dashboard()
        let app = WeekpaceController(ui: ui)
        let menus = app.menus()
        let items = menus.items.compactMap(\.submenu).flatMap(\.items)
        let keys = Set(items.filter { $0.keyEquivalentModifierMask.contains(.command) && $0.action != nil }.map(\.keyEquivalent))
        #expect(keys.isSuperset(of: ["r",",","w","q","c"]))
    }

    private func click(in window: NSWindow, x: Double, fromTop y: Double) async throws {
        let point = NSPoint(x: x, y: window.frame.height-y)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                      context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        // Only deliver events to the test's own window. No system-wide UI permission is necessary.
        let down = try event(.leftMouseDown)
        let up = try event(.leftMouseUp)
        window.sendEvent(down)
        window.sendEvent(up)
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test func dashboardButtonsCanBeClickedInNativeWindow() async throws {
        _ = NSApplication.shared
        let key = UUID().uuidString
        defer { UserDefaults(suiteName: key)?.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: try #require(UserDefaults(suiteName: key)))
        ui.board = boardForPreview()
        let app = WeekpaceController(ui: ui)
        app.configureWindow()
        let window = try #require(app.window)
        defer { ui.sheet = nil; window.close() }
        app.reveal()
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        try await click(in: window, x: window.frame.width - 69, fromTop: 427)
        #expect(ui.range == 28)
        try await click(in: window, x: window.frame.width - 34, fromTop: 21)
        #expect(ui.sheet == .preferences)
        ui.sheet = nil
        try await Task.sleep(for: .milliseconds(500))
        try await click(in: window, x: window.frame.width * 0.50, fromTop: 192)
        #expect(ui.sheet == .details(.claude))
        ui.sheet = nil
        try await Task.sleep(for: .milliseconds(500))
        try await click(in: window, x: window.frame.width * 0.82, fromTop: 192)
        #expect(ui.sheet == .details(.gemini))
    }

    @Test func menuBarPopoverReopensDashboardAndLinksToTheRightPlan() async throws {
        _ = NSApplication.shared
        let key = UUID().uuidString
        defer { UserDefaults(suiteName: key)?.removePersistentDomain(forName: key) }
        let ui = Dashboard(preferences: try #require(UserDefaults(suiteName: key)))
        ui.board = boardForPreview()
        let app = WeekpaceController(ui: ui)
        app.configureWindow()
        let window = try #require(app.window)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer {
            app.popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(item)
            ui.sheet = nil
            window.close()
        }
        let anchor = try #require(item.button)
        anchor.title = ui.menuTitle
        // A new status item receives an on-screen position asynchronously.
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let w = anchor.window, let screen = w.screen, screen.frame.intersects(w.frame),
               w.frame.maxY >= screen.visibleFrame.maxY { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        app.popover.animates = false
        app.popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        try await Task.sleep(for: .milliseconds(120))
        #expect(app.popover.isShown)
        let panel = try #require(app.popover.contentViewController?.view.window)
        try await click(in: panel, x: 140, fromTop: panel.frame.height - 30)
        #expect(window.isVisible)
        #expect(!app.popover.isShown)
        for (provider, y) in [(Provider.codex, 100.0), (.claude, 200.0), (.gemini, 300.0)] {
            window.performClose(nil)
            app.popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
            try await Task.sleep(for: .milliseconds(120))
            let newPanel = try #require(app.popover.contentViewController?.view.window)
            try await click(in: newPanel, x: 140, fromTop: y)
            #expect(ui.sheet == .details(provider))
            #expect(window.isVisible)
            #expect(!app.popover.isShown)
            ui.sheet = nil
            try await Task.sleep(for: .milliseconds(450))
        }
    }
}
