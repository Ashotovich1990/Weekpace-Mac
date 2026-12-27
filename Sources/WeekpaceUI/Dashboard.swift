import Foundation
import SwiftUI
import WeekpaceCore

enum Sheet: Identifiable, Equatable {
    case preferences, details(Provider)
    var id: String {
        if case .details(let p) = self { return p.rawValue }
        return "Settings"
    }
}
struct Board {
    let now: Date
    let reports: [Report]
    let providers: [Provider]
    let history: [Day]
    let priority: Provider?
    let missing: Set<Provider>
    let errors: Set<Provider>
    let loaded: Bool
    let recent: [Provider: RecentPace]

    func comparison(_ provider: Provider) -> RecentPace.Outcome {
        guard let report = reports.first(where: { $0.provider == provider }),
              let tracker = recent[provider] else { return .unavailable(.noWeek) }
        return tracker.compare(report)
    }
    func change(for report: Report) -> RecentPace.Change? {
        guard let change = recent[report.provider]?.change(for: report),
              Display.percent(change.previous, for: report.provider) != Display.percent(change.current, for: report.provider)
        else { return nil }
        return change
    }
    var allWeeklyLimitsReached: Bool {
        !reports.isEmpty && reports.allSatisfy { !$0.stale && $0.weekly?.used == 100 }
    }
    var menuTitle: String {
        reports.map { r in
            guard let meter = r.weekly else { return "—" }
            return (r.stale ? "~" : "") + Display.percent(meter.used, for: r.provider)
        }.joined(separator: "  ·  ")
    }
    init(now: Date, data: ScanResult?, live: [Provider: Reading], issues: [Provider: LimitIssue] = [:],
         recent: [Provider: RecentPace] = [:], selected: Set<Provider> = Set(Provider.allCases)) {
        self.now = now
        loaded = data != nil
        let scan = data ?? ScanResult()
        missing = scan.missing.intersection(selected)
        errors = scan.errors.intersection(selected)
        providers = Provider.allCases.filter(selected.contains)
        // A scan can finish while the user is changing the selection.
        let ledger = selected.count == Provider.allCases.count ? scan.ledger
            : Ledger(scan.ledger.requests.filter { selected.contains($0.provider) })
        reports = providers.map {
            Report($0, now: now, ledger: ledger, live: live[$0], log: scan.codexLimit, issue: issues[$0])
        }
        history = ledger.days(28, now: now)
        priority = Report.priority(reports)
        var updated = recent.filter { selected.contains($0.key) }
        for report in reports {
            updated[report.provider, default: RecentPace(report.provider)].update(report)
        }
        self.recent = updated
    }
}

@MainActor
final class Dashboard: ObservableObject {
    private let preferences: UserDefaults
    private let reader = LocalReader()
    private var data: ScanResult?
    private var live: [Provider: Reading]
    private var issues: [Provider: LimitIssue] = [:]
    private var lastScan: Date?
    private var attempts: [Provider: Date] = [:]
    @Published private(set) var selected: Set<Provider>
    @Published private(set) var isSettingUp = false
    @Published private(set) var checking: Set<Provider> = []
    @Published private(set) var scanning = false
    var busy: Bool { scanning || !checking.isEmpty }
    @Published var board: Board
    @Published var range: Int { didSet { preferences.set(range, forKey: "days") } }
    @Published var metric: Metric { didSet { preferences.set(metric.rawValue, forKey: "metric") } }
    @Published var menuBar: MenuBarStyle { didSet { preferences.set(menuBar.rawValue, forKey: "menuBar") } }
    @Published var automatic: Bool { didSet { preferences.set(automatic, forKey: "automatic") } }
    @Published private(set) var weekHistory: WeekHistory
    @Published private(set) var resetHistory: ResetHistory
    @Published var keepWeeks: Bool {
        didSet {
            preferences.set(keepWeeks, forKey: "keepWeeks")
            updateWeeks()
        }
    }
    @Published var sheet: Sheet?
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let restored = Set((preferences.stringArray(forKey: "providers") ?? []).compactMap(Provider.init(rawValue:)))
        let initial = restored.isEmpty ? Set(Provider.allCases) : restored
        selected = initial
        let saved = preferences.integer(forKey: "days")
        range = [7,14,28].contains(saved) ? saved : 7
        metric = Metric(rawValue: preferences.string(forKey: "metric") ?? "") ?? .total
        // Earlier builds saved a yes-or-no choice for the numbers. A saved choice carries over. Bars are the default.
        menuBar = MenuBarStyle(rawValue: preferences.string(forKey: "menuBar") ?? "")
            ?? (preferences.object(forKey: "showNumbers") as? Bool).map { $0 ? .numbers : .icon } ?? .bars
        automatic = preferences.object(forKey: "automatic") as? Bool ?? true
        let savedReadings = preferences.data(forKey: "latest")
            .flatMap { try? JSONDecoder().decode([Provider:Reading].self, from: $0) } ?? [:]
        live = savedReadings
        // Remember only the provider name. A stale saved reading must not regain
        // eligibility on launch, or suppress the first automatic sign-in check.
        let signedOut = Set((preferences.stringArray(forKey: "signedOutProviders") ?? [])
            .compactMap(Provider.init(rawValue:)))
        let restoredIssues = Dictionary(uniqueKeysWithValues: signedOut.map { ($0, LimitIssue.signedOut) })
        issues = restoredIssues
        // Older builds could save just Claude's model limits. Retry once on launch
        // without discarding those limits or delaying the missing weekly bar.
        attempts = savedReadings.filter { provider, reading in
            !signedOut.contains(provider) && (provider != .claude || reading.weekly != nil)
        }.mapValues(\.observed)
        let now = Date()
        let remember = preferences.bool(forKey: "keepWeeks")
        keepWeeks = remember
        weekHistory = WeekHistory(data: remember ? preferences.data(forKey: "weeklyChecks") : nil, now: now)
        resetHistory = ResetHistory(data: remember ? preferences.data(forKey: "weeklyResetChanges") : nil, now: now)
        board = Board(now: now, data: nil, live: savedReadings, issues: restoredIssues, selected: initial)
        updateWeeks(cleanup: true)
    }
    /// Called by the app delegate before the first automatic refresh.
    func prepareForLaunch() {
        let existing = ["providers", "latest", "days", "metric", "automatic", "showNumbers", "menuBar", "keepWeeks", "weeklyChecks"]
        isSettingUp = !existing.contains { preferences.object(forKey: $0) != nil }
    }

    func setProviders(_ providers: Set<Provider>) {
        guard !providers.isEmpty else { return }
        if !providers.isSubset(of: selected) { data = nil }
        selected = providers
        preferences.set(Provider.allCases.filter(providers.contains).map(\.rawValue), forKey: "providers")
        isSettingUp = false
        lastScan = nil
        if case .details(let p) = sheet, !providers.contains(p) { sheet = nil }
        updateBoard()
    }

    var chartDays: [Day] { Array(board.history.suffix(range)) }
    var menuTitle: String { menuBar == .numbers && !isSettingUp ? board.menuTitle : "" }
    /// Nil leaves the plain icon: during setup, for the other styles, and if there were ever no plan to draw.
    var menuBarBars: MenuBarBars? {
        menuBar == .bars && !isSettingUp && !board.reports.isEmpty ? MenuBarBars(board.reports) : nil
    }
}

struct RefreshPlan {
    var scan = false
    var clients = Set<Provider>()
    init(now: Date, visible: Bool, automatic: Bool, manual: Bool, lastScan: Date?,
         attempts: [Provider: Date], readings: [Provider: Reading], selected: Set<Provider> = Set(Provider.allCases)) {
        scan = manual || now.timeIntervalSince(lastScan ?? .distantPast) >= (visible ? 45 : 150)
        guard automatic || manual else { return }
        for p in selected {
            let last = attempts[p] ?? .distantPast
            let since = now.timeIntervalSince(last)
            let windows = [readings[p]?.weekly].compactMap { $0 } + (readings[p]?.extras ?? [])
            let reset = windows.contains { last < $0.reset && $0.reset <= now }
            if manual || since < 0 || since >= (visible ? 900 : 1800) || reset {
                clients.insert(p)
            }
        }
    }
}
private actor LocalReader {
    private let store: LogStore
    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        store = LogStore(codex: home.appendingPathComponent(".codex"),
                         claude: home.appendingPathComponent(".claude"),
                         gemini: home.appendingPathComponent(".gemini/antigravity-cli"))
    }
    func latest(_ providers: Set<Provider>) -> ScanResult { store.scan(now: Date(), selected: providers) }
}
extension Dashboard {
    private func updateBoard() {
        board = Board(now: Date(), data: data, live: live, issues: issues, recent: board.recent, selected: selected)
        if keepWeeks { updateWeeks() }
    }

    private func updateWeeks(cleanup: Bool = false) {
        let resetKey = "weeklyResetChanges"
        var changes = keepWeeks ? resetHistory : ResetHistory()
        if keepWeeks {
            let signedOut = Set(issues.compactMap { $0.value == .signedOut ? $0.key : nil })
            changes.update(board.reports, now: Date(), signedOut: signedOut)
        }
        if changes != resetHistory || cleanup {
            resetHistory = changes
            if let data = changes.data { preferences.set(data, forKey: resetKey) }
            else { preferences.removeObject(forKey: resetKey) }
        }
        let key = "weeklyChecks"
        guard keepWeeks else {
            if weekHistory != WeekHistory() { weekHistory = WeekHistory() }
            if preferences.object(forKey: key) != nil { preferences.removeObject(forKey: key) }
            return
        }
        var updated = weekHistory
        // Enabling history just after wake may precede the next dashboard refresh.
        updated.update(board.reports, now: Date())
        if updated == weekHistory && !cleanup { return }
        weekHistory = updated
        if let data = updated.data { preferences.set(data, forKey: key) }
        else { preferences.removeObject(forKey: key) }
    }
    func accept(_ result: Result<Reading,LimitIssue>, for provider: Provider) {
        checking.remove(provider)
        // Keep sign-outs even for a now-hidden provider. Its saved reading must
        // stay stale if reselected, including after a relaunch.
        guard selected.contains(provider) || result == .failure(.signedOut) else { return }
        let wasSignedOut = issues[provider] == .signedOut
        switch result {
        case .success(let reading):
            guard reading.origin.provider == provider && reading.origin != .codexLog else { return }
            live[provider] = reading
            issues[provider] = nil
            if let encoded = try? JSONEncoder().encode(live) { preferences.set(encoded, forKey: "latest") }
        case .failure(let error):
            if !wasSignedOut { issues[provider] = error }
        }
        if wasSignedOut != (issues[provider] == .signedOut) {
            let names = Provider.allCases.filter { issues[$0] == .signedOut }.map(\.rawValue)
            if names.isEmpty { preferences.removeObject(forKey: "signedOutProviders") }
            else { preferences.set(names, forKey: "signedOutProviders") }
        }
        updateBoard()
    }
    func refreshPlan(now: Date, visible: Bool, manual: Bool) -> RefreshPlan {
        RefreshPlan(now: now, visible: visible, automatic: automatic, manual: manual,
                    lastScan: lastScan, attempts: attempts, readings: live, selected: selected)
    }
    func refresh(visible: Bool = true, manual: Bool = false) {
        guard !isSettingUp else { return }
        let now = Date()
        let plan = refreshPlan(now: now, visible: visible, manual: manual)
        if plan.scan && !scanning {
            scanning = true
            let requested = selected
            Task {
                let scan = await reader.latest(requested)
                scanning = false
                guard requested == selected else { refresh(visible: visible); return }
                data = scan
                lastScan = Date()
                updateBoard()
            }
        }
        for p in plan.clients where !checking.contains(p) {
            checking.insert(p)
            attempts[p] = now
            Task {
                guard selected.contains(p) else { checking.remove(p); attempts[p] = nil; return }
                let result = await Task.detached(priority: .utility) { () -> Result<Reading,LimitIssue> in
                    do { return .success(try Providers().refresh(p)) }
                    catch { return .failure(error as? LimitIssue ?? .unexpected) }
                }.value
                accept(result, for: p)
            }
        }
        if now.timeIntervalSince(board.now) > 10 { updateBoard() }
    }
}
