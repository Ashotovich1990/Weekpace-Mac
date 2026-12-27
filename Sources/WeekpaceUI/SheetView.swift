import SwiftUI
import WeekpaceCore

struct SheetView: View {
    @ObservedObject var ui: Dashboard
    var sheet: Sheet
    @State private var showingActivity: Bool

    init(ui: Dashboard, sheet: Sheet, showingActivity: Bool = false) {
        self.ui = ui
        self.sheet = sheet
        _showingActivity = State(initialValue: showingActivity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                switch sheet {
                case .preferences:
                    Image(systemName: "gearshape").font(.system(size: 19)).foregroundStyle(Color.secondaryInk)
                    Text("Weekpace settings")
                case .details(let p):
                    ProviderSymbol(provider: p)
                    Text("\(p.rawValue) usage")
                }
                Spacer()
                if case .details = sheet {
                    Picker("Show", selection: $showingActivity) {
                        Text("Usage").tag(false)
                        Text("Folders & weeks").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().font(.system(size: 12))
                    .frame(width: 190)
                }
                Button("Done") { ui.sheet = nil }.keyboardShortcut(.defaultAction).controlSize(.regular)
                    .font(.system(size: 13))
            }
            .font(.system(size: 20, weight: .semibold))
            .padding(.horizontal, 23).padding(.vertical, 17)
            Rectangle().fill(Color.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch sheet {
                    case .preferences: settings
                    case .details(let p):
                        if let r = ui.board.reports.first(where: { $0.provider == p }) {
                            if showingActivity {
                                if ui.keepWeeks {
                                    ResetChangeList(changes: ui.resetHistory.changes(for: p, now: r.now))
                                    SavedWeekView(provider: p, checks: ui.weekHistory.finished(p, now: r.now))
                                    Rectangle().fill(Color.rule).frame(height: 1)
                                }
                                FolderActivity(report: r, loaded: ui.board.loaded, missing: ui.board.missing.contains(p),
                                               incomplete: ui.board.errors.contains(p))
                            } else {
                                details(r)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(23)
            }
            .id(showingActivity)
        }
        .foregroundStyle(Color.ink).background(Color.panel)
        .frame(width: 516, height: 620)
        .onExitCommand { ui.sheet = nil }
    }

    @ViewBuilder private var settings: some View {
        section("Providers")
        ProviderChoices(selection: Binding(get: { ui.selected }, set: { selection in
            ui.setProviders(selection)
            ui.refresh()
        }), installed: Providers().installed)
        Text("Choose at least one tool. Weekpace checks limits and reads local sessions only for the providers you select.")
            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $ui.automatic) {
                setting("Check limits automatically", "Every 15 minutes while open and every 30 minutes in the menu bar. Press ⌘R for a manual check.")
            }
            .onChange(of: ui.automatic) { _, value in if value { ui.refresh() } }
            Rectangle().fill(Color.rule).frame(height: 1)
            Toggle(isOn: $ui.keepWeeks) {
                setting("Remember weekly checks", "Save four weeks of percentages and changed reset estimates on this Mac. Find them in Folders & weeks. Turning this off clears the history.")
            }
            Rectangle().fill(Color.rule).frame(height: 1)
            HStack(alignment: .top, spacing: 12) {
                setting("Show in the menu bar", ui.menuBar.help(ui.board.providers))
                Picker("Show in the menu bar", selection: $ui.menuBar) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().fixedSize()
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
        section("How it works")
        info("scope", "Pacing toward 100%", "The tick marks time elapsed. Targets spread the remaining allowance evenly until reset. On the last day, pts/h means percentage points per hour.")
        info("clock", "Recent pace", "Weekpace compares checks one to three hours apart on the same meter. Provider rounding affects this estimate. The recent pace calculation stays in memory.")
        info("chart.bar", "Local token counts", "Each card covers its own reset cycle. The chart uses local calendar days. Counts include cache reads, writes and output. Click a provider in the chart to isolate it.")
        info("lock", "Data and privacy", "Weekpace reads Codex and Claude Code logs and Gemini’s local Antigravity usage metadata. The signed-in CLIs report limits. It saves settings and latest readings on this Mac, plus weekly history if enabled. It doesn’t store prompts or send model requests.")
        Text("Closing the window keeps Weekpace in the menu bar. Press ⌘Q to quit.")
            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func setting(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(body).font(.system(size: 12)).foregroundStyle(Color.secondaryInk).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func info(_ symbol: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(Color.secondaryInk)
            setting(title, body)
        }
    }
    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 16, weight: .semibold))
    }
    private func pair(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Color.secondaryInk).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 3)
            Text(value).fontWeight(.medium).monospacedDigit().textSelection(.enabled)
        }.font(.system(size: 13)).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func hourlyPace(_ report: Report, target: Double) -> some View {
        pair("Needed to reach 100%", Display.rate(target))
            .help("Average percentage points per hour needed from now until reset.")
        switch ui.board.comparison(report.provider) {
        case .measured(let sample):
            let interval = Display.left(sample.to.timeIntervalSince(sample.from))
            let change = sample.change.formatted(.number.precision(.fractionLength(0...2)))
            pair("Recent pace · \(interval)", Display.rate(sample.rate))
                .help("\(Display.when(sample.from)) – \(Display.when(sample.to)). Change in percentage points was \(change).")
            pair("Projected at recent pace", Display.percent(sample.finish, for: report.provider))
                .help("Estimated from provider readings. A rounded percentage can hide small changes.")
        case .unchanged(let from, let to, _):
            pair("Last \(Display.left(to.timeIntervalSince(from)))", "No visible change")
                .help("The provider may round the percentage, so small changes can be invisible.")
        case .unavailable(.collecting):
            Text("Recent pace needs two usage checks at least an hour apart within the last three hours.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        case .unavailable:
            EmptyView()
        }
    }

    @ViewBuilder private func details(_ r: Report) -> some View {
        let p = r.provider
        if let meter = r.weekly, let pace = r.pace {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Weekly limit").font(.system(size: 14, weight: .semibold))
                    if r.stale { SmallPill(text: "Last known", tint: .caution) }
                    Spacer()
                    Text("\(Display.percent(meter.used, for: p)) used").fontWeight(.semibold).foregroundStyle(p.textColor)
                }
                UsageTrack(used: meter.used, expected: pace.expected, provider: p, height: 9)
                pair("Remaining", "\(Display.percent(pace.remaining, for: p)) · \(Display.left(meter.reset.timeIntervalSince(r.now)))")
                pair("Resets locally", Display.when(meter.reset))
                if let warning = ui.resetHistory.warning(r) {
                    let message = warning == .finalDay
                        ? "At least a quarter of the weekly allowance remains with a day or less to go."
                        : "An earlier estimate pointed to the next 24 hours. The provider now shows a later date. Only the current estimate is used for pace."
                    Label(message, systemImage: "clock.badge.exclamationmark")
                        .font(.system(size: 12)).foregroundStyle(Color.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = ui.board.change(for: r) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(p.textColor)
                        Text(Display.changeDetail(note, provider: p))
                            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                    }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                }
                if let target = r.hourlyTarget {
                    if let projected = pace.projected {
                        pair("Projected at weekly pace", Display.percent(projected, for: p))
                    }
                    Rectangle().fill(Color.rule).frame(height: 1)
                    hourlyPace(r, target: target)
                }
                ForEach(Array(PaceWindow.all(in: r).enumerated()), id: \.offset) { _, window in
                    Rectangle().fill(Color.rule).frame(height: 1)
                    limit(window, p)
                }
            }.padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
        } else {
            info("clock", "Weekly limit unavailable", Display.issue(r.issue, provider: p) + " Local totals cover the last seven days.")
            ForEach(Array(PaceWindow.all(in: r).enumerated()), id: \.offset) { _, window in
                VStack(alignment: .leading, spacing: 12) {
                    limit(window, p)
                }.padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            section("Tokens on this Mac")
            Text("\(Display.when(r.start)) – now").font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            if ui.board.missing.contains(p) {
                Text("The local session folder is unavailable.").foregroundStyle(Color.caution)
            } else if !ui.board.loaded {
                Text("Reading local sessions…").foregroundStyle(Color.secondaryInk)
            } else {
                if ui.board.errors.contains(p) { Text("Some session files could not be read.").foregroundStyle(Color.caution) }
                pair("Fresh input", r.tokens.input.formatted())
                pair("Cache writes", r.tokens.writes.formatted())
                pair("Cache reads", r.tokens.reads.formatted())
                pair("Output", r.tokens.output.formatted())
                Rectangle().fill(Color.rule).frame(height: 1)
                pair("All tokens", r.tokens.total.formatted())
            }
        }
        if !r.models.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                section("By model")
                ForEach(r.models) { model in pair(model.name, model.tokens.total.formatted()) }
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            if let reading = r.reading {
                let source: String = switch reading.origin {
                case .claudeCLI: "Claude Code /usage"
                case .codexCLI: "Codex app server"
                case .codexLog: "Codex session log"
                case .geminiCLI: "Antigravity CLI · agy usage"
                }
                Text("\(source) · \(Display.when(reading.observed))").fontWeight(.medium)
            }
            if let problem = r.issue, r.weekly != nil {
                Text(Display.issue(problem, provider: p)).foregroundStyle(Color.caution)
            }
            if p == .gemini {
                Text("Google reports the shared Gemini model quota. Local totals come from Antigravity CLI metadata. Output includes reasoning. Other devices and models can affect the quota.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The account limit can include other devices. Token totals include only local logs. Model choice and caching can change how much of the limit a request uses.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Refresh usage") { ui.refresh(manual: true) }.disabled(ui.busy)
        }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk).lineSpacing(2)
    }

    /// One narrower limit on its own clock. A short window shows what remains, a model week gets a target.
    @ViewBuilder private func limit(_ w: PaceWindow, _ p: Provider) -> some View {
        let name = w.meter.name
        pair("\(name) limit", "\(Display.percent(w.meter.used, for: p)) used")
        UsageTrack(used: w.meter.used, expected: w.short ? nil : w.pace.expected, provider: p, height: 7)
            .accessibilityLabel("\(name) usage")
        pair("Remaining", "\(Display.percent(w.remaining, for: p)) · \(Display.left(w.timeLeft))")
        if case .target(let goal, let byReset) = w.advice {
            pair(byReset ? "Target by reset" : "Target in 24 hours", Display.percent(goal, for: p) + " used")
        }
        pair("Resets locally", Display.when(w.meter.reset))
        if w.shared {
            Text(w.advice == .reached(othersOpen: true)
                 ? "\(name) is at its limit. The weekly plan has room for other models."
                 : "\(name) use also counts toward the weekly limit.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
