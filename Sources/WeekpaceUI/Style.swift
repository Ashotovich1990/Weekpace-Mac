import SwiftUI
import WeekpaceCore

extension Color {
    static func tone(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let paper = tone(0xF5F6F8,0x16181C)
    static let panel = tone(0xFFFFFF,0x21242A)
    static let ink = tone(0x1B2330,0xF4F6FB)
    static let secondaryInk = tone(0x5D687A,0xB1BAC9)
    static let quiet = tone(0x697488,0x9EAABC)
    static let rule = tone(0xE4E8ED,0x363C46)
    static let soft = tone(0xF1F3F6,0x30353E)
    static let highlight = tone(0x485AE1,0xA3ACFF)
    static let caution = tone(0x9B560E,0xF9B96B)
    static let positive = tone(0x0A856B,0x4CD5B5)
}
extension Provider {
    var tint: Color {
        switch self {
        case .codex: .tone(0x0B9E8C,0x39C7B0)
        case .claude: .tone(0xE37B53,0xF3946B)
        case .gemini: .tone(0x5072EA,0x91ABFF)
        }
    }
    var textColor: Color {
        switch self {
        case .codex: .tone(0x017565,0x64D7C1)
        case .claude: .tone(0xB9512C,0xFEA682)
        case .gemini: .tone(0x3458CE,0xABBFFF)
        }
    }
}
struct ProviderSymbol: View {
    let provider: Provider
    var size: CGFloat = 32
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(provider.tint.opacity(0.14))
            if provider == .codex {
                Path { path in
                    path.move(to: CGPoint(x: 0.23*size, y: 0.32*size))
                    path.addLine(to: CGPoint(x: 0.43*size, y: 0.50*size))
                    path.addLine(to: CGPoint(x: 0.23*size, y: 0.68*size))
                    path.move(to: CGPoint(x: 0.5*size, y: 0.69*size))
                    path.addLine(to: CGPoint(x: 0.76*size, y: 0.69*size))
                }.stroke(provider.textColor, style: StrokeStyle(lineWidth: size * 0.078, lineCap: .round, lineJoin: .round))
            } else if provider == .gemini {
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.67, weight: .semibold))
                    .foregroundStyle(provider.textColor)
            } else {
                ForEach(0..<12, id: \.self) { index in
                    Capsule().fill(provider.tint)
                        .frame(width: size * (index.isMultiple(of: 3) ? 0.076 : 0.069), height: size * 0.355)
                        .offset(y: -size * 0.154)
                        .rotationEffect(.degrees(Double(index) * 30 + 10))
                }
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}
struct Brand: View {
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(Provider.allCases[i].tint)
                    .frame(width: 3.5, height: CGFloat(8 + i*4))
                    .offset(y: CGFloat(2-i)*2)
            }
        }.rotationEffect(.degrees(12)).accessibilityHidden(true)
    }
}
struct PlainIcon: View {
    let symbol: String
    let label: String
    var action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovered ? Color.ink : Color.secondaryInk)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
                .background(hovered ? Color.ink.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label).onHover { hovered = $0 }
    }
}
struct Surface: ViewModifier {
    var hovered: Bool = false
    func body(content: Content) -> some View {
        content
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(hovered ? Color.quiet.opacity(0.55) : .rule, lineWidth: 1))
            .shadow(color: .black.opacity(hovered ? 0.065 : 0.026), radius: hovered ? 8 : 4, x: 0, y: 2)
    }
}
struct UsageTrack: View {
    var used: Double
    var expected: Double? = nil
    var provider: Provider
    private var tint: Color { provider.tint }
    var height: CGFloat = 12
    var body: some View {
        GeometryReader { frame in
            let w = frame.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.14))
                if used > 0 {
                    Capsule().fill(tint).frame(width: max(3, w * min(100, used) / 100))
                }
                if let expected {
                    Capsule().fill(Color.ink)
                        .frame(width: 2.5, height: height + 6)
                        .overlay(Capsule().stroke(Color.panel, lineWidth: 1.15))
                        .offset(x: max(0, min(w-2.5, w * expected / 100 - 1.25)))
                }
            }
            .frame(width: w, height: height, alignment: .leading)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Usage")
        .accessibilityValue(Display.percent(used, for: provider) + (expected.map { " used, \(Display.percent($0)) elapsed" } ?? " used"))
        .help(expected == nil ? "Share used" : "The dark tick marks the share of the week that has passed.")
    }
}
struct SmallPill: View {
    let text: String
    var tint: Color = .secondaryInk
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.84)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint.opacity(0.09), in: Capsule())
    }
}
