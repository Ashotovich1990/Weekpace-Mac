import SwiftUI
import WeekpaceCore

/// The first run only checks for executable files. No CLI runs or session scans until the user continues.
struct Welcome: View {
    @ObservedObject var ui: Dashboard
    let installed: Set<Provider>
    @State private var choice: Set<Provider>
    @State private var automatic = true

    init(ui: Dashboard, installed: Set<Provider>) {
        self.ui = ui
        self.installed = installed
        _choice = State(initialValue: installed)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Brand()
                Text("Weekpace").font(.system(size: 15, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Which plans do you use?").font(.system(size: 28, weight: .bold)).tracking(-0.6)
                Text(installed.isEmpty
                     ? "No supported command-line tools were found. Choose a provider to see local logs, or install its tool and sign in for limits."
                     : "Select the tools you use. You can change this anytime in Settings.")
                    .foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
            ProviderChoices(selection: $choice, installed: installed, allowEmpty: true)
            Toggle(isOn: $automatic) {
                Text("Check account limits automatically").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 13, weight: .medium))
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "lock").frame(width: 16)
                Text("Weekpace counts tokens from the selected tools’ local sessions. Limit checks use their signed-in command-line tools and may contact those providers. Weekpace sends no prompts.")
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            HStack {
                if choice.isEmpty {
                    Text("Select at least one plan.").foregroundStyle(Color.secondaryInk)
                }
                Spacer()
                Button("Open dashboard") {
                    ui.automatic = automatic
                    ui.setProviders(choice)
                    ui.refresh()
                }
                .buttonStyle(.borderedProminent).tint(Color.highlight)
                .disabled(choice.isEmpty).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 446, alignment: .leading).padding(30)
        .modifier(Surface()).foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper)
        .ignoresSafeArea()
    }
}

struct ProviderChoices: View {
    @Binding var selection: Set<Provider>
    let installed: Set<Provider>
    var allowEmpty = false

    private func tool(_ p: Provider) -> String {
        switch p {
        case .codex: "Codex CLI"
        case .claude: "Claude Code"
        case .gemini: "Google Antigravity CLI (agy)"
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            ForEach(Provider.allCases) { p in
                if p != Provider.allCases.first { Rectangle().fill(Color.rule).frame(height: 1) }
                let selected = selection.contains(p)
                let last = !allowEmpty && selected && selection.count == 1
                Toggle(isOn: Binding(get: { selection.contains(p) }, set: { enabled in
                    var copy = selection
                    if enabled { copy.insert(p) } else { copy.remove(p) }
                    if allowEmpty || !copy.isEmpty { selection = copy }
                })) {
                    HStack(spacing: 10) {
                        ProviderSymbol(provider: p, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.rawValue).font(.system(size: 13, weight: .semibold))
                            Text(tool(p)).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                        }
                        Spacer(minLength: 6)
                        if installed.contains(p) {
                            SmallPill(text: "Detected", tint: .positive)
                        } else {
                            SmallPill(text: "CLI not found")
                        }
                    }
                }
                .toggleStyle(.switch).controlSize(.small).disabled(last)
                .help(last ? "Enable another provider before switching this one off."
                      : "Track \(p.rawValue) on this Mac. Limits require a signed-in CLI.")
            }
        }
        .padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
    }
}
