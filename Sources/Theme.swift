import AppKit
import CoreText
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// Navy ink on off-white (or the reverse in dark mode), with orange kept for the few things that matter.
struct Theme {
    let background: Color
    let ink: Color
    let muted: Color
    let rule: Color      // hairlines between parts of a card
    let stripe: Color    // every second row
    let hover: Color
    let dots: Color      // the dotted shadow behind a card

    static let light = Theme(background: Color(hex: 0xF9FAFC), ink: Color(hex: 0x0F172A),
                             muted: Color(hex: 0x64748B), rule: Color(hex: 0xCCD5E1),
                             stripe: Color(hex: 0xEEF2F7), hover: Color(hex: 0xFED6A9, opacity: 0.6),
                             dots: Color(hex: 0x0F172A))
    static let dark = Theme(background: Color(hex: 0x0F172A), ink: Color(hex: 0xF9FAFC),
                            muted: Color(hex: 0x94A3B8), rule: Color(hex: 0x334155),
                            stripe: Color(hex: 0x1E293B, opacity: 0.7), hover: Color(hex: 0xFDBA74, opacity: 0.18),
                            dots: Color(hex: 0xF9FAFC, opacity: 0.55))

    static let orange = Color(hex: 0xFDBA74)
    static let orangeInk = Color(hex: 0x431407)
    static let signal = Color(hex: 0xFF5500)

    static func of(_ scheme: ColorScheme) -> Theme { scheme == .dark ? dark : light }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.light
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Everything is set in one monospaced face: the bundled JetBrains Mono, or the system one if it is missing.
enum Mono {
    enum Weight: String {
        case regular = "Regular", medium = "Medium", bold = "Bold"
    }

    private static let bundled: Bool = {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "JetBrainsMono-Regular", size: 12) != nil
    }()

    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        if bundled { return .custom("JetBrainsMono-\(weight.rawValue)", fixedSize: size) }
        let system: Font.Weight = weight == .bold ? .bold : weight == .medium ? .medium : .regular
        return .system(size: size, weight: system, design: .monospaced)
    }
}

enum Metrics {
    static let width: CGFloat = 480
    static let margin: CGFloat = 12
    static let rowHeight: CGFloat = 38
    static let columnHeaderHeight: CGFloat = 20
    static let border: CGFloat = 2
    static let legendRise: CGFloat = 8      // how far the legend sticks out above the card's top border
    static let shadow: CGFloat = 6
    static let portWidth: CGFloat = 54
    static let usageWidth: CGFloat = 60
    static let actionsWidth: CGFloat = 62
    static let cellPadding: CGFloat = 8

    /// Height of a card with this many rows, including its legend and shadow.
    static func cardHeight(rows: Int) -> CGFloat {
        legendRise + border + legendRise + columnHeaderHeight + CGFloat(rows) * rowHeight + border + shadow
    }
}

/// The staggered dots that stand in for a drop shadow. Only the strips that show past the card are drawn.
struct DotShadow: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = row % 2 == 0 ? 0 : 1.75
                let inBottomStrip = y >= size.height - Metrics.shadow - 2
                while x < size.width {
                    if inBottomStrip || x >= size.width - Metrics.shadow - 2 {
                        path.addRect(CGRect(x: x, y: y, width: 1, height: 1.5))
                    }
                    x += 3.5
                }
                y += 2.15
                row += 1
            }
            context.fill(path, with: .color(color))
        }
    }
}

/// A box with a 2-point border, a legend set into its top edge and a dotted shadow.
struct Card<Legend: View, Content: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder let legend: Legend
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.top, Metrics.legendRise)
            .padding(Metrics.border)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.background)
            .overlay { Rectangle().strokeBorder(theme.ink, lineWidth: Metrics.border) }
            .background { DotShadow(color: theme.dots).offset(x: Metrics.shadow, y: Metrics.shadow) }
            .overlay(alignment: .topLeading) {
                legend
                    .font(Mono.font(12, .bold))
                    .padding(.horizontal, 6)
                    .background(theme.background)
                    .offset(x: 10, y: -Metrics.legendRise)
            }
            .padding(.top, Metrics.legendRise)
            .padding([.trailing, .bottom], Metrics.shadow)
    }
}

/// A raised rectangular button: orange for the main action, grey for the rest.
struct RaisedButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        RaisedButton(configuration: configuration, primary: primary)
    }

    private struct RaisedButton: View {
        let configuration: Configuration
        let primary: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let pressed = configuration.isPressed
            let ink = primary ? Theme.orangeInk : Color(hex: 0x0F172A)
            let fill = primary ? (hovering || pressed ? Color(hex: 0xFB923C) : Theme.orange)
                               : (hovering || pressed ? Color(hex: 0xCBD5E1) : Color(hex: 0xE2E8F0))
            let shape = RoundedRectangle(cornerRadius: 3)
            configuration.label
                .font(Mono.font(11, .medium))
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(fill, in: shape)
                .overlay { Bevel().padding(1) }
                .overlay { shape.strokeBorder(ink, lineWidth: 1) }
                .background { shape.fill(.black.opacity(pressed ? 0 : 0.22)).offset(x: 2, y: 2) }
                .offset(x: pressed ? 1 : 0, y: pressed ? 1 : 0)
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }
    }

    /// Light along the top and left, dark along the bottom and right.
    private struct Bevel: View {
        var body: some View {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                Path { p in
                    p.move(to: CGPoint(x: 0.5, y: h))
                    p.addLine(to: CGPoint(x: 0.5, y: 0.5))
                    p.addLine(to: CGPoint(x: w, y: 0.5))
                }.stroke(.white.opacity(0.4), lineWidth: 1)
                Path { p in
                    p.move(to: CGPoint(x: w - 0.5, y: 0))
                    p.addLine(to: CGPoint(x: w - 0.5, y: h - 0.5))
                    p.addLine(to: CGPoint(x: 0, y: h - 0.5))
                }.stroke(.black.opacity(0.3), lineWidth: 1)
            }
        }
    }
}

/// A text link with a dotted underline that turns solid on hover.
struct TextLink: View {
    let title: String
    var warns = false
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Mono.font(10.5))
                .underline(true, pattern: hovering ? .solid : .dot)
                .foregroundStyle(hovering && warns ? Theme.signal : theme.ink)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A one-point dotted rule.
struct DottedRule: View {
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0.5))
                p.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
            }.stroke(theme.muted, style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
        }
        .frame(height: 1)
    }
}
