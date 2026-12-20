import SwiftUI
import AppKit
import Combine
import WeekpaceCore

@MainActor public func runWeekpace() {
    let app = NSApplication.shared
    let delegate = WeekpaceController(ui: Dashboard())
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

@MainActor final class WeekpaceController: NSObject, NSApplicationDelegate {
    let ui: Dashboard
    var window: NSWindow?
    let popover = NSPopover()
    private var item: NSStatusItem?
    private let symbol: NSImage? = {
        let icon = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "Weekpace")
        icon?.isTemplate = true
        return icon
    }()
    private var shownBars: MenuBarBars?
    private var observation: AnyCancellable?
    private var timer: Timer?

    init(ui: Dashboard) { self.ui = ui }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ui.prepareForLaunch()
        configureWindow()
        NSApp.mainMenu = menus()
        window?.setFrameAutosaveName("WeekpaceDashboard")
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item = status
        if let button = status.button {
            button.target = self
            button.action = #selector(toggleQuickView)
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        observation = ui.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.updateMenuBar()
        }
        updateMenuBar()
        reveal()
        NSApp.activate(ignoringOtherApps: true)
        ui.refresh()
        let tick = Timer(timeInterval: 30, target: self, selector: #selector(periodicRefresh), userInfo: nil, repeats: true)
        tick.tolerance = 4
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(periodicRefresh),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }
    func configureWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 774),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Weekpace"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.isRestorable = false
        w.contentView = NSHostingView(rootView: Overview(ui: ui))
        w.minSize = NSSize(width: 836, height: 698)
        w.center()
        window = w
        popover.behavior = .transient
        popover.contentSize = QuickView.size(for: ui.board.reports.count)
        popover.contentViewController = NSHostingController(rootView: QuickView(ui: ui, open: { [weak self] in
            self?.reveal()
        }))
    }
    private func updateMenuBar() {
        if let button = item?.button { show(in: button) }
    }
    /// Bars, numbers or the icon alone. The tooltip and the VoiceOver summary are the same for each.
    func show(in button: NSStatusBarButton) {
        let bars = ui.menuBarBars
        // Draw a new image only when a bar or its tick has moved.
        if bars != shownBars || button.image == nil {
            button.image = bars?.image ?? symbol
            shownBars = bars
        }
        button.title = ui.menuTitle
        button.imagePosition = ui.menuTitle.isEmpty ? .imageOnly : .imageLeading
        if ui.isSettingUp {
            button.toolTip = "Weekpace · Choose providers"
            button.setAccessibilityLabel(button.toolTip)
            return
        }
        let summary = ui.board.reports.map { r in
            r.provider.rawValue + "  " + (r.weekly.map { Display.percent($0.used, for: r.provider) + " used" } ?? "Limit unavailable")
                + (r.stale ? " (last known)" : "")
        }.joined(separator: "\n")
        button.toolTip = summary
        button.setAccessibilityLabel("Weekpace. " + summary)
    }
    @objc private func periodicRefresh() {
        let visible = (window?.isVisible == true && window?.isMiniaturized == false && !NSApp.isHidden) || popover.isShown
        ui.refresh(visible: visible)
    }
    @objc private func toggleQuickView() {
        if ui.isSettingUp { reveal(); return }
        if popover.isShown { popover.performClose(nil); return }
        popover.contentSize = QuickView.size(for: ui.board.reports.count)
        guard let button = item?.button else { return }
        ui.refresh()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    @objc func reveal() {
        popover.performClose(nil)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        if NSApp.delegate === self { NSApp.activate(ignoringOtherApps: true) }
    }
    @objc private func settings() { reveal(); if !ui.isSettingUp { ui.sheet = .preferences } }
    @objc private func refresh() { ui.refresh(manual: true) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reveal()
        ui.refresh()
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if item != nil { ui.refresh() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }
    func menus() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            bar.addItem(item)
            return submenu
        }
        let app = menu("Weekpace")
        app.addItem(withTitle: "About Weekpace", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Weekpace", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Weekpace", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = menu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let view = menu("View")
        view.addItem(withTitle: "Show Dashboard", action: #selector(reveal), keyEquivalent: "1").target = self
        view.addItem(withTitle: "Refresh Usage", action: #selector(refresh), keyEquivalent: "r").target = self
        let windowMenu = menu("Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windowMenu
        return bar
    }
}
