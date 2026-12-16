import SwiftUI
import WeekpaceCore

struct FolderActivity: View {
    let report: Report
    let loaded: Bool
    let missing: Bool
    let incomplete: Bool
    @State private var selection = 0
    @State private var metric = Metric.total

    private var selected: ActivityWeek { report.activity[selection] }
    private var maximum: Int { report.activity.map { metric.count($0.tokens) }.max() ?? 0 }
    private func weekName(_ w: ActivityWeek) -> String {
        if w.id == 0 { return report.weekly == nil ? "Last 7 days" : "This week" }
        let start = w.start.formatted(.dateTime.month(.abbreviated).day())
        let end = w.end.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day())
        return "\(start) – \(end)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Text("Tokens on this Mac").font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("Count", selection: $metric) {
                    ForEach(Metric.allCases) { item in Text(item.rawValue).tag(item) }
                }
                .labelsHidden().frame(width: 176).accessibilityLabel("Token type")
            }
            if !loaded {
                Text("Reading local sessions…").foregroundStyle(Color.secondaryInk)
            } else if missing {
                Text("The local session folder is unavailable.").foregroundStyle(Color.caution)
            } else {
                if incomplete {
                    Text("Some session files could not be read. These totals may be incomplete.").foregroundStyle(Color.caution)
                }
                VStack(spacing: 4) {
                    ForEach(report.activity) { week in weekButton(week) }
                }
                Text(report.weekly == nil
                     ? "Select a period to see its working folders. These seven-day periods count back from now."
                     : "Select a period to see its working folders. Previous weeks count back seven days at a time from this week’s start.")
                    .font(.system(size: 12)).lineSpacing(2).foregroundStyle(Color.secondaryInk)
                Rectangle().fill(Color.rule).frame(height: 1)
                folders
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weekButton(_ week: ActivityWeek) -> some View {
        let active = week.id == selection
        let count = metric.count(week.tokens)
        let ratio = Double(count) / Double(max(1, maximum))
        return Button {
            selection = week.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? report.provider.textColor : Color.quiet)
                Text(weekName(week)).fontWeight(active ? .semibold : .regular)
                    .lineLimit(1).minimumScaleFactor(0.82).frame(width: 119, alignment: .leading)
                GeometryReader { geo in
                    Capsule().fill(Color.rule)
                        .overlay(alignment: .leading) {
                            Capsule().fill(report.provider.tint.opacity(active ? 1 : 0.55))
                                .frame(width: geo.size.width * ratio)
                        }
                }.frame(height: 7)
                Text(count.formatted()).fontWeight(.medium).monospacedDigit()
                    .frame(minWidth: 96, alignment: .trailing).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(active ? report.provider.tint.opacity(0.11) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(weekName(week)), \(count.formatted()) tokens")
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .help(interval(week))
    }
    private func interval(_ week: ActivityWeek) -> String {
        Display.when(week.start) + " – " + (week.id == 0 ? "now" : Display.when(week.end))
    }

    private var ordered: [FolderUsage] {
        selected.folders.sorted {
            let a = metric.count($0.tokens), b = metric.count($1.tokens)
            return a == b ? ($0.name ?? "") < ($1.name ?? "") : a > b
        }
    }

    @ViewBuilder private var folders: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Working folders").font(.system(size: 16, weight: .semibold))
            Text(interval(selected)).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
        }
        let total = metric.count(selected.tokens)
        if total == 0 {
            Text("No matching tokens in the local logs for this period.")
                .foregroundStyle(Color.secondaryInk)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(ordered.filter { metric.count($0.tokens) > 0 }) { folder in
                    let count = metric.count(folder.tokens)
                    HStack(spacing: 8) {
                        Image(systemName: folder.name == nil ? "questionmark.folder" : "folder")
                            .foregroundStyle(Color.quiet)
                        Text(verbatim: folder.name ?? "Folder unavailable").lineLimit(1).truncationMode(.middle)
                            .help(folder.name ?? "The local log has no usable working folder.")
                        Spacer(minLength: 10)
                        Text(Display.percent(100 * Double(count) / Double(total)))
                            .foregroundStyle(Color.secondaryInk).monospacedDigit()
                        Text(count.formatted()).monospacedDigit().fontWeight(.medium)
                            .frame(minWidth: 100, alignment: .trailing).textSelection(.enabled)
                    }
                }
            }
        }
        Text("Folders with the same name are grouped. Shares use local tokens for the selected period. Subscription limits can include other devices.")
            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk).lineSpacing(2)
    }
}
