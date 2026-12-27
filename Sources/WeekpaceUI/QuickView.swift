import SwiftUI
import WeekpaceCore

struct QuickView: View {
    static func size(for count: Int) -> CGSize {
        CGSize(width: 324, height: 108 + 102 * CGFloat(max(1, count)))
    }
    @ObservedObject var ui: Dashboard
    var open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Brand()
                Text("Weekpace").font(.system(size: 15, weight: .semibold))
                Spacer()
                if ui.busy { ProgressView().controlSize(.small).padding(.trailing, 7) }
                else {
                    PlainIcon(symbol: "arrow.clockwise", label: "Refresh usage") { ui.refresh(manual: true) }
                }
                PlainIcon(symbol: "gearshape", label: "Settings") { open(); ui.sheet = .preferences }
            }.padding(.bottom, 7)
            ForEach(ui.board.reports) { r in
                Rectangle().fill(Color.rule).frame(height: 1)
                Button { open(); ui.sheet = .details(r.provider) } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 7) {
                            ProviderSymbol(provider: r.provider, size: 24)
                            Text(r.provider.rawValue).font(.system(size: 14, weight: .semibold))
                            if r.stale { Text("Last known").font(.caption).foregroundStyle(Color.caution) }
                            Spacer()
                            Text(r.weekly.map { Display.percent($0.used, for: r.provider) + " used this week" } ?? "—")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        if let meter = r.weekly, let pace = r.pace {
                            UsageTrack(used: meter.used, expected: pace.expected, provider: r.provider, height: 8)
                        }
                        if let session = r.sessionWarning {
                            HStack {
                                Text(Display.sessionBalance(session, for: r.provider))
                                Spacer()
                                Text("Resets " + Display.resetTime(session.reset))
                            }.foregroundStyle(Color.caution).font(.system(size: 12, weight: .semibold))
                                .lineLimit(1).minimumScaleFactor(0.85)
                        } else {
                            HStack {
                                let available = ui.board.loaded && !ui.board.missing.contains(r.provider)
                                Text(available ? "\(Display.number(r.tokens.total)) tokens" : "—")
                                Spacer()
                                if let meter = r.weekly {
                                    Text("Resets in " + Display.left(meter.reset.timeIntervalSince(r.now)))
                                } else { Text("Last 7 days") }
                            }.foregroundStyle(Color.secondaryInk).font(.system(size: 12))
                        }
                    }.frame(maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Rectangle().fill(Color.rule).frame(height: 1)
            HStack(spacing: 9) {
                Button(action: open) {
                    HStack {
                        Text("Open dashboard").fontWeight(.medium)
                        Spacer()
                        Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 33)
                    .background(Color.soft, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
                PlainIcon(symbol: "power", label: "Quit Weekpace") { NSApp.terminate(nil) }
            }.padding(.top, 13)
        }
        .padding(.horizontal, 17).padding(.vertical, 13).foregroundStyle(Color.ink)
        .frame(width: 324, height: Self.size(for: ui.board.reports.count).height).background(Color.panel)
    }
}
