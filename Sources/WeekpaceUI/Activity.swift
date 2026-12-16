import SwiftUI
import WeekpaceCore

struct ChartScale {
    let top: Double
    init(_ values: [Int]) {
        let step = max(1, Double(values.max() ?? 0) / 4)
        let base = pow(10, floor(log10(step)))
        let rounded = [1, 1.25, 1.5, 2, 2.5, 3, 4, 5, 6, 7.5, 8, 10].first { $0 >= step / base } ?? 10
        top = base * rounded * 4
    }
    func height(_ tokens: Int, in space: Double) -> Double { max(0, Double(tokens) / top * space) }
    static func slot(at x: Double, width: Double, count: Int) -> Int? {
        guard count > 0, width > 0, x >= 0, x <= width else { return nil }
        return min(count-1, Int((x / width) * Double(count)))
    }
}

struct Activity: View {
    @ObservedObject var ui: Dashboard
    @State private var focus: Provider?
    @State private var hover: Int?
    @State private var pinned: Int?
    private var days: [Day] { ui.chartDays }
    private var metric: Metric { ui.metric }
    private var selected: Int? { pinned ?? hover }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                Text("Token activity").font(.system(size: 18, weight: .semibold))
                Spacer()
                Menu {
                    Picker("Tokens", selection: $ui.metric) {
                        ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text(metric.rawValue)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.secondaryInk)
                    .padding(.horizontal, 5).padding(.vertical, 5).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Choose which local tokens to count in this chart.")
                HStack(spacing: 2) {
                    ForEach([7,14,28], id: \.self) { n in
                        Button {
                            ui.range = n
                            pinned = nil
                            hover = nil
                        } label: {
                            Text("\(n)D").font(.system(size: 12, weight: .semibold))
                                .frame(width: 42, height: 24)
                                .foregroundStyle(ui.range == n ? Color.ink : Color.secondaryInk)
                                .background(ui.range == n ? Color.panel : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .shadow(color: ui.range == n ? .black.opacity(0.075) : .clear, radius: 1.2, y: 1)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Last \(n) days")
                            .accessibilityAddTraits(ui.range == n ? [.isSelected] : [])
                    }
                }.padding(3).background(Color.soft, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 19) {
                ForEach(ui.board.providers) { p in legend(p) }
                Spacer(minLength: 10)
                if let start = days.first, let last = days.last {
                    Text(start.date.formatted(.dateTime.month(.abbreviated).day()) + " – " + last.date.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                }
            }.padding(.top, 7).padding(.bottom, 20)
            if !ui.board.loaded {
                HStack { ProgressView().controlSize(.small); Text("Reading local sessions…") }
                    .foregroundStyle(Color.secondaryInk).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if days.allSatisfy({ combined($0) == 0 }) {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar").font(.system(size: 26)).foregroundStyle(Color.quiet)
                    Text("No local tokens in this view").font(.system(size: 14, weight: .semibold))
                    Text("Try another range or provider. New activity appears as you work.")
                        .foregroundStyle(Color.secondaryInk).font(.system(size: 12))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                plot
            }
        }
        .padding(.horizontal, 21).padding(.top, 17).padding(.bottom, 16)
        .modifier(Surface())
        .onChange(of: ui.metric) { _,_ in pinned = nil; hover = nil }
        .onChange(of: ui.board.providers) { _,_ in pinned = nil; hover = nil; focus = nil }
        .onChange(of: ui.range) { _,_ in pinned = nil; hover = nil }
        .onChange(of: days.last?.date) { _,_ in pinned = nil; hover = nil }
    }
    private func legend(_ p: Provider) -> some View {
        let total = days.map { metric.count($0[p]) }.reduce(0,+)
        let active = focus == nil || focus == p
        let available = ui.board.loaded && !ui.board.missing.contains(p)
        return Button {
            focus = focus == p ? nil : p
            pinned = nil
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(active ? p.tint : Color.rule).frame(width: 10, height: 10)
                Text(p.rawValue).foregroundStyle(Color.secondaryInk)
                Text(available ? Display.number(total) : "—").fontWeight(.semibold)
            }.font(.system(size: 13)).foregroundStyle(Color.ink)
                .opacity(active ? 1 : 0.62).padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(active ? [.isSelected] : [])
            .help("\(p.rawValue) · \(total.formatted()) tokens\n" + (focus == p ? "Show all providers" : "Show only \(p.rawValue)"))
    }
    private func combined(_ day: Day) -> Int {
        metric.count(day, focus: focus)
    }
    private var plot: some View {
        let data = days
        let scale = ChartScale(data.map(combined))
        return GeometryReader { frame in
            let height = max(1, frame.size.height - 29)
            let inset: CGFloat = 52
            let width = max(1, frame.size.width - inset)
            let slot = width / CGFloat(max(1, data.count))
            let bar = max(2, min(60, slot * (ui.range == 7 ? 0.52 : 0.62)))
            ZStack(alignment: .topLeading) {
                ForEach(0...4, id: \.self) { step in
                    let y = height * CGFloat(4 - step) / 4
                    Text(Display.number(Int((scale.top * Double(step) / 4).rounded())))
                        .font(.system(size: 11.5)).foregroundStyle(Color.quiet)
                        .frame(width: inset-11, alignment: .trailing).position(x: (inset-11)/2, y: y)
                    Path { path in
                        path.move(to: CGPoint(x: inset, y: y))
                        path.addLine(to: CGPoint(x: width+inset, y: y))
                    }.stroke(Color.rule, style: StrokeStyle(lineWidth: 1, dash: step == 0 ? [] : [4,4]))
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(data.enumerated()), id: \.element.id) { i, day in
                        column(day, i, width: slot, height: height, bar: bar, scale: scale)
                    }
                }
                .frame(width: width, height: height + 29, alignment: .bottom)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hover = ChartScale.slot(at: point.x, width: width, count: data.count)
                    case .ended: hover = nil
                    }
                }
                .offset(x: inset)
                if let i = selected, data.indices.contains(i) {
                    let x = (CGFloat(i) + 0.5) * slot
                    let tipX = x > width * 0.5 ? x - bar/2 - 113 : x + bar/2 + 113
                    tooltip(data[i]).frame(width: 199)
                        .position(x: inset + tipX, y: min(56, height/2))
                        .allowsHitTesting(false)
                }
            }
        }
    }
    private func column(_ day: Day, _ i: Int, width: Double, height: Double, bar: Double, scale: ChartScale) -> some View {
        let providers = ui.board.providers.filter { focus == nil || focus == $0 }
        let spoken = providers.map { $0.rawValue + " " + metric.count(day[$0]).formatted() }.joined(separator: ", ")
        let today = i == ui.range - 1
        let active = selected == i
        let label = ui.range == 7 ? day.date.formatted(.dateTime.weekday(.abbreviated).day()) : day.date.formatted(.dateTime.day())
        return Button {
            pinned = pinned == i ? nil : i
        } label: {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 6).fill(active ? Color.ink.opacity(0.035) : .clear)
                        .frame(width: min(width,bar+16), height: height)
                    VStack(spacing: 0) {
                        ForEach(providers.reversed()) { provider in
                            let value = metric.count(day[provider])
                            if value > 0 {
                                Rectangle().fill(provider.tint).frame(height: max(2, scale.height(value, in: height)))
                            }
                        }
                    }.frame(width: bar)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 1, bottomTrailingRadius: 1, topTrailingRadius: 5))
                        .opacity(selected == nil || active ? 1 : 0.56)
                }.frame(height: height, alignment: .bottom)
                Text(ui.range == 28 && !today && i % 3 != 0 ? "" : label)
                    .font(.system(size: 11.5, weight: today || active ? .semibold : .regular))
                    .foregroundStyle(today || active ? Color.ink : Color.secondaryInk)
                    .lineLimit(1).frame(height: 15).padding(.top, 10).padding(.bottom, 4)
            }
            .frame(width: width).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(day.date.formatted(date: .long, time: .omitted)), \(spoken)")
            .accessibilityHint("Pin daily totals")
    }
    private func tooltip(_ day: Day) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(day.date.formatted(.dateTime.weekday().month().day())).fontWeight(.semibold)
                Spacer()
                if pinned != nil { Image(systemName: "pin.fill").font(.system(size: 10)) }
            }
            ForEach(ui.board.providers) { p in
                if focus == nil || focus == p {
                    HStack(spacing: 6) {
                        Circle().fill(p.tint).frame(width: 7, height: 7)
                        Text(p.rawValue).foregroundStyle(Color.secondaryInk)
                        Spacer()
                        Text(ui.board.missing.contains(p) ? "—" : metric.count(day[p]).formatted()).monospacedDigit()
                    }
                }
            }
        }.font(.system(size: 12)).padding(12)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rule))
            .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
    }
}
