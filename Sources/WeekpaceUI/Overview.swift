import SwiftUI
import WeekpaceCore

struct Overview: View {
    @ObservedObject var ui: Dashboard
    private var board: Board { ui.board }
    var body: some View {
        if ui.isSettingUp {
            Welcome(ui: ui, installed: Providers().installed)
        } else {
            dashboard
        }
    }
    private var dashboard: some View {
        VStack(spacing: 0) {
            titlebar
            VStack(spacing: 17) {
                HStack(alignment: .center) {
                    Text("Weekly usage").font(.system(size: 30, weight: .bold)).tracking(-0.7)
                    Spacer(minLength: 12)
                    suggestion
                }
                .frame(height: 48)
                HStack(alignment: .top, spacing: 13) {
                    ForEach(board.reports) { report in
                        PlanCard(ui: ui, report: report)
                    }
                }
                Activity(ui: ui)
                footer
            }
            .padding(.horizontal, 26)
            .padding(.top, 4)
            .padding(.bottom, 17)
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .ignoresSafeArea()
        .sheet(item: $ui.sheet) { item in SheetView(ui: ui, sheet: item) }
    }
    private var titlebar: some View {
        HStack(spacing: 9) {
            Brand()
            Text("Weekpace").font(.system(size: 14, weight: .semibold))
            Spacer()
            if ui.busy {
                ProgressView().controlSize(.small)
                Text(board.loaded ? "Refreshing…" : "Reading usage…")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            } else {
                status
            }
            PlainIcon(symbol: "arrow.clockwise", label: "Refresh usage (⌘R)") { ui.refresh(manual: true) }
                .disabled(ui.busy)
            PlainIcon(symbol: "gearshape", label: "Settings (⌘,)") { ui.sheet = .preferences }
        }
        .padding(.leading, 87).padding(.trailing, 19).frame(height: 43)
    }
    private var status: some View {
        let dates = board.reports.compactMap { $0.reading?.observed }
        let partial = board.reports.contains { $0.stale || $0.weekly == nil }
        let text = partial ? "Partial data" : "Checked " + Display.age(dates.min() ?? board.now, now: board.now)
        return HStack(spacing: 6) {
            Circle().fill(partial ? Color.caution : Color.positive).frame(width: 6, height: 6)
            Text(text).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
        }
        .help(board.reports.map { r in
            r.provider.rawValue + "  " + (r.reading.map { Display.when($0.observed) } ?? "No reading")
        }.joined(separator: "\n"))
    }
    @ViewBuilder private var suggestion: some View {
        if board.providers.count > 1, let first = board.priority, let r = board.reports.first(where: { $0.provider == first }),
           let pace = r.pace, let w = r.weekly {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.right.circle.fill").font(.system(size: 17)).foregroundStyle(first.tint)
                Text("Prioritize \(first.rawValue)").fontWeight(.semibold).foregroundStyle(first.textColor)
                Text("·").foregroundStyle(Color.quiet)
                Text("\(Display.percent(pace.remaining, for: first)) left before \(w.reset.formatted(.dateTime.weekday(.wide)))’s reset")
                    .foregroundStyle(Color.secondaryInk)
            }.lineLimit(1).font(.system(size: 13))
                .help("This plan has the most weekly allowance left per hour among plans without a low session warning.")
        } else if !ui.busy && board.allWeeklyLimitsReached {
            Label("All weekly limits reached", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.positive).fontWeight(.medium)
        } else {
            Text(board.now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.system(size: 14)).foregroundStyle(Color.secondaryInk)
        }
    }
    private var footer: some View {
        HStack(spacing: 7) {
            Image(systemName: "internaldrive").font(.system(size: 12, weight: .medium))
            if board.errors.isEmpty && board.missing.isEmpty {
                Text("Limits cover your account. Tokens are local. The chart uses calendar days.")
            } else {
                Text("Some local activity is unavailable. Open a plan for details.").foregroundStyle(Color.caution)
            }
            Spacer()
            Button { ui.sheet = .preferences } label: {
                Label("How it works", systemImage: "info.circle")
            }.buttonStyle(.plain)
        }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk).padding(.horizontal, 3)
    }
}

private struct PlanCard: View {
    @ObservedObject var ui: Dashboard
    let report: Report
    @State private var hover = false
    private var p: Provider { report.provider }
    private var tokens: String {
        if !ui.board.loaded || ui.board.missing.contains(p) { return "—" }
        return Display.number(report.tokens.total)
    }
    var body: some View {
        Button { ui.sheet = .details(p) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    ProviderSymbol(provider: p, size: 28)
                    Text(p.rawValue).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 2)
                    if report.stale {
                        SmallPill(text: "Last known", tint: .caution)
                    } else if let session = report.sessionWarning {
                        SmallPill(text: Display.sessionBalance(session, for: p), tint: .caution)
                            .help(Display.limitSummary(report))
                    } else if let extra = report.extras.max(by: { $0.used < $1.used }) {
                        let label = Display.sessionLabel(extra)
                        SmallPill(text: "\(label) \(Display.percent(extra.used, for: p))", tint: extra.used >= 90 ? .caution : .secondaryInk)
                            .help("\(extra.name) · \(Display.percent(extra.used, for: p)) used · resets \(Display.when(extra.reset))")
                    } else if let week = report.weekly {
                        Text("\(Display.left(week.reset.timeIntervalSince(report.now))) left")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.secondaryInk)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(hover ? p.textColor : Color.quiet.opacity(0.7))
                }
                if let w = report.weekly, let pace = report.pace {
                    usage(w, pace)
                } else { waiting }
            }
            .padding(.horizontal, 16).padding(.vertical, 18)
            .frame(maxWidth: .infinity, minHeight: 265, maxHeight: 265, alignment: .topLeading)
            .modifier(Surface(hovered: hover))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("\(p.rawValue), \(Display.limitSummary(report)), \(tokens) local tokens")
        .accessibilityHint("Show usage details")
    }
    @ViewBuilder private func usage(_ w: Meter, _ pace: Pace) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 7) {
            Text(Display.percent(w.used, for: p))
                .font(.system(size: 39, weight: .semibold, design: .rounded)).tracking(-1.1)
                .lineLimit(1).minimumScaleFactor(0.54)
                .contentTransition(.numericText())
            Text("used").font(.system(size: 12)).fixedSize().foregroundStyle(Color.secondaryInk)
            Spacer(minLength: 5)
            VStack(alignment: .trailing, spacing: 1) {
                Text(tokens).font(.system(size: 19, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
                    .help("\(report.tokens.total.formatted()) tokens since \(Display.when(report.start))")
                Text("local tokens").font(.system(size: 11.5)).fixedSize().foregroundStyle(Color.secondaryInk)
            }.alignmentGuide(.lastTextBaseline) { $0[.bottom] - 1 }
        }
        .padding(.top, 13).padding(.bottom, 15)
        UsageTrack(used: w.used, expected: pace.expected, provider: p)
        HStack(spacing: 5) {
            let diff = w.used - pace.expected
            let points = Int(abs(diff).rounded())
            if report.stale, let date = report.reading?.observed {
                Text("Checked \(Display.age(date, now: report.now))").foregroundStyle(Color.caution)
            } else if let session = report.sessionWarning {
                Label(session.used >= 100 ? "Limit reached" : "Near \(Display.sessionLabel(session)) limit",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.caution)
            } else if report.blocked {
                Text("Short limit reached").foregroundStyle(Color.caution)
            } else if w.used >= 100 {
                Text("Weekly limit reached").foregroundStyle(p.textColor)
            } else if let notice = ui.resetHistory.warning(report) {
                Text(notice == .finalDay ? "25%+ left on final day" : "Reset estimate moved")
                    .foregroundStyle(Color.caution)
                    .help("Open usage details to check the current reset estimate and remaining capacity.")
            } else if let note = ui.board.change(for: report) {
                Text(Display.changeTitle(note)).foregroundStyle(p.textColor)
                    .help(Display.changeDetail(note, provider: p))
            } else if points < 2 {
                Text("On pace").foregroundStyle(p.textColor)
            } else {
                Text("\(points) pts \(diff > 0 ? "ahead of" : "behind") pace").foregroundStyle(p.textColor)
            }
            Spacer()
            if let session = report.sessionWarning {
                Text("Resets in \(Display.left(session.reset.timeIntervalSince(report.now)))")
                    .foregroundStyle(Color.caution)
            } else if report.extras.isEmpty {
                Text("\(Display.percent(pace.expected)) elapsed").foregroundStyle(Color.secondaryInk)
            } else {
                Text("\(Display.left(w.reset.timeIntervalSince(report.now))) left").foregroundStyle(Color.secondaryInk)
            }
        }.font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85).padding(.top, 10)
        Spacer(minLength: 7)
        Rectangle().fill(Color.rule).frame(height: 1)
        Spacer(minLength: 7)
        VStack(spacing: 10) {
            let finalDay = w.reset.timeIntervalSince(report.now) <= 86400
            let label = finalDay ? "By reset" : "24h target"
            if let session = report.sessionWarning {
                row("clock", "\(Display.sessionLabel(session)) reset", Display.resetTime(session.reset))
            } else {
                row("scope", label, Display.target(report, compact: true))
                    .help("The target spreads remaining usage evenly until reset. On the last day, pts/h means percentage points per hour.")
            }
            row("calendar", "Weekly reset", Display.resetTime(w.reset)).help(Display.when(w.reset))
        }
    }
    private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(Color.quiet)
            Text(label).foregroundStyle(Color.secondaryInk)
            Spacer(minLength: 5)
            Text(value).fontWeight(.medium).foregroundStyle(Color.ink)
        }.font(.system(size: 12.5)).lineLimit(1).minimumScaleFactor(0.85)
    }
    private var waiting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 8)
            Text(tokens).font(.system(size: 37, weight: .semibold, design: .rounded))
            Text("Local tokens · last 7 days").foregroundStyle(Color.secondaryInk)
            Spacer()
            Rectangle().fill(Color.rule).frame(height: 1)
            Spacer()
            Label(ui.checking.contains(p) ? "Checking weekly limit…" : "Weekly limit unavailable", systemImage: "clock")
                .fontWeight(.medium)
            if let session = report.sessionWarning {
                row("clock", "\(Display.sessionLabel(session)) reset", Display.resetTime(session.reset))
            } else {
                Text(ui.checking.contains(p) ? "Using the signed-in CLI." : Display.issue(report.issue, provider: p))
                    .foregroundStyle(Color.secondaryInk).font(.system(size: 12.5)).lineLimit(2)
            }
        }.frame(maxHeight: .infinity, alignment: .leading)
    }
}
