import PunpunMeTokenCore
import SwiftUI

/// The same themes and colors as WhereIsPP (https://github.com/p2sk8/WhereIsPP).
enum AppTheme: String, CaseIterable, Identifiable {
    case p2sk8Cobalt, nativeGlass, catppuccinMocha, retroTerminal

    static let storageKey = "theme"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .p2sk8Cobalt: "P2SK8 Cobalt"
        case .nativeGlass: "Native Glass"
        case .catppuccinMocha: "Catppuccin Mocha"
        case .retroTerminal: "Retro Terminal"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .p2sk8Cobalt:
            ThemePalette(
                isDark: true, fontDesign: .rounded, showsBlueprintGrid: true,
                background: Color(hex: 0x091145).opacity(0.88),
                divider: Color(hex: 0x3D63FF).opacity(0.26),
                pill: Color(hex: 0x3D63FF).opacity(0.22),
                primary: Color(hex: 0xF5F7FF), secondary: Color(hex: 0x9BB2FF), accent: Color(hex: 0x3D63FF),
                normal: Color(hex: 0x3D63FF), warning: Color(hex: 0xFFD166), critical: Color(hex: 0xFF5C7A))
        case .nativeGlass:
            ThemePalette(
                isDark: nil, fontDesign: .default, showsBlueprintGrid: false,
                background: .clear,
                divider: Color.primary.opacity(0.14),
                pill: Color.primary.opacity(0.08),
                primary: .primary, secondary: .secondary, accent: .accentColor,
                normal: .blue, warning: .yellow, critical: .red)
        case .catppuccinMocha:
            ThemePalette(
                isDark: true, fontDesign: .rounded, showsBlueprintGrid: false,
                background: Color(hex: 0x1E1E2E).opacity(0.88),
                divider: Color(hex: 0x313244).opacity(0.9),
                pill: Color(hex: 0x313244).opacity(0.9),
                primary: Color(hex: 0xCDD6F4), secondary: Color(hex: 0xA6ADC8), accent: Color(hex: 0xB4BEFE),
                normal: Color(hex: 0x89B4FA), warning: Color(hex: 0xF9E2AF), critical: Color(hex: 0xF38BA8))
        case .retroTerminal:
            ThemePalette(
                isDark: true, fontDesign: .monospaced, showsBlueprintGrid: false,
                background: Color(hex: 0x070C09).opacity(0.93),
                divider: Color(hex: 0x33FF88).opacity(0.20),
                pill: Color(hex: 0x33FF88).opacity(0.12),
                primary: Color(hex: 0x33FF88), secondary: Color(hex: 0x6DB88B), accent: Color(hex: 0x33FF88),
                normal: Color(hex: 0x33FF88), warning: Color(hex: 0xFFB84D), critical: Color(hex: 0xFF5C5C))
        }
    }
}

struct ThemePalette {
    /// nil follows the system's light or dark appearance.
    let isDark: Bool?
    let fontDesign: Font.Design
    let showsBlueprintGrid: Bool
    let background: Color
    let divider: Color
    let pill: Color
    let primary: Color
    let secondary: Color
    let accent: Color
    let normal: Color
    let warning: Color
    let critical: Color

    func bar(_ level: UsageLevel) -> Color {
        switch level {
        case .normal: normal
        case .warning: warning
        case .critical: critical
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = AppTheme.p2sk8Cobalt.palette
}

extension EnvironmentValues {
    var palette: ThemePalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension View {
    /// Applies the theme's text colors, font, background and appearance.
    func themed(_ theme: AppTheme) -> some View {
        modifier(ThemeModifier(palette: theme.palette))
    }
}

private struct ThemeModifier: ViewModifier {
    @Environment(\.colorScheme) private var systemScheme
    let palette: ThemePalette

    func body(content: Content) -> some View {
        content
            .foregroundStyle(palette.primary)
            .fontDesign(palette.fontDesign)
            .tint(palette.accent)
            .background {
                ZStack {
                    palette.background
                    if palette.showsBlueprintGrid { BlueprintGrid() }
                }
            }
            .environment(\.palette, palette)
            .environment(\.colorScheme, palette.isDark.map { $0 ? .dark : .light } ?? systemScheme)
    }
}

struct PillButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(palette.pill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct BlueprintGrid: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for x in stride(from: 18, to: size.width, by: 18) {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: 18, to: size.height, by: 18) {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(Color(red: 0.35, green: 0.55, blue: 1, opacity: 0.09)), lineWidth: 0.6)
        }
        .allowsHitTesting(false)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
