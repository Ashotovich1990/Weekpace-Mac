import SwiftUI
import WeekpaceCore

struct SavedWeekView: View {
    let provider: Provider
    let checks: [WeekHistory.Check]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Last four weeks").font(.system(size: 16, weight: .semibold))
            if checks.isEmpty {
                Text("Your last check for each week will appear after that meter resets.")
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryInk)
            } else {
                Text("Each row shows the last check before reset. Usage may have increased afterward. Weeks without a check are omitted.")
                    .font(.system(size: 12)).lineSpacing(2)
                    .foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                ForEach(checks) { row in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(row.scope.label).fontWeight(.medium)
                                Text("·").foregroundStyle(Color.secondaryInk)
                                Text("Reset \(Display.when(row.reset))")
                            }
                            let gap = Display.left(row.reset.timeIntervalSince(row.observed))
                            Text("Checked \(Display.when(row.observed)) · \(gap) left")
                                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                        }
                        Spacer(minLength: 0)
                        Text(Display.percent(row.used, for: provider)).font(.system(size: 18, weight: .semibold))
                            .monospacedDigit().foregroundStyle(provider.textColor).fixedSize()
                    }
                    .font(.system(size: 13))
                    .accessibilityElement(children: .combine)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 9))
                }
                if provider == .claude && checks.contains(where: { $0.scope != .claude }) {
                    Text("Model usage also counts toward All models.")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                }
            }
        }
    }
}
