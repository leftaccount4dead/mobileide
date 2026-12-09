import SwiftUI

/// The app-wide colour and type system. Dark-first, with a matching light palette.
enum ThemeMode: String, CaseIterable, Codable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon.stars.fill"
        case .light: return "sun.max.fill"
        }
    }
}

struct Palette {
    let isDark: Bool
    let background: Color
    let surface: Color
    let surfaceAlt: Color
    let surfaceRaised: Color
    let border: Color
    let borderStrong: Color
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    let accent: Color
    let accentPressed: Color
    let accentSoft: Color
    let mint: Color
    let danger: Color
    let warning: Color
    let codeBackground: Color
    let selection: Color
    let shadow: Color
    let insertion: Color
    let removal: Color

    static let dark = Palette(
        isDark: true,
        background: Color(hex: 0x0A0C11),
        surface: Color(hex: 0x11141C),
        surfaceAlt: Color(hex: 0x161A24),
        surfaceRaised: Color(hex: 0x1C2130),
        border: Color(hex: 0x232938),
        borderStrong: Color(hex: 0x333B4F),
        textPrimary: Color(hex: 0xE9EDF6),
        textSecondary: Color(hex: 0x9BA4B8),
        textTertiary: Color(hex: 0x6B7488),
        accent: Color(hex: 0x7C93FF),
        accentPressed: Color(hex: 0x5E77F0),
        accentSoft: Color(hex: 0x7C93FF).opacity(0.16),
        mint: Color(hex: 0x3EE0B2),
        danger: Color(hex: 0xFF6472),
        warning: Color(hex: 0xFFC061),
        codeBackground: Color(hex: 0x0C0F16),
        selection: Color(hex: 0x7C93FF).opacity(0.28),
        shadow: Color.black.opacity(0.45),
        insertion: Color(hex: 0x3EE0B2).opacity(0.10),
        removal: Color(hex: 0xFF6472).opacity(0.10)
    )

    static let light = Palette(
        isDark: false,
        background: Color(hex: 0xF4F6FB),
        surface: Color(hex: 0xFFFFFF),
        surfaceAlt: Color(hex: 0xF7F9FC),
        surfaceRaised: Color(hex: 0xEEF1F8),
        border: Color(hex: 0xDFE4EE),
        borderStrong: Color(hex: 0xC5CCDA),
        textPrimary: Color(hex: 0x131722),
        textSecondary: Color(hex: 0x5A6377),
        textTertiary: Color(hex: 0x8A93A6),
        accent: Color(hex: 0x4B63E8),
        accentPressed: Color(hex: 0x3A50CC),
        accentSoft: Color(hex: 0x4B63E8).opacity(0.12),
        mint: Color(hex: 0x0F9E7A),
        danger: Color(hex: 0xD63A4C),
        warning: Color(hex: 0xB4791A),
        codeBackground: Color(hex: 0xFFFFFF),
        selection: Color(hex: 0x4B63E8).opacity(0.18),
        shadow: Color(hex: 0x1A2030).opacity(0.10),
        insertion: Color(hex: 0x0F9E7A).opacity(0.10),
        removal: Color(hex: 0xD63A4C).opacity(0.10)
    )

    static func resolved(_ mode: ThemeMode, scheme: ColorScheme) -> Palette {
        switch mode {
        case .dark: return .dark
        case .light: return .light
        case .system: return scheme == .dark ? .dark : .light
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette.dark
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

enum Typography {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Shared spacing scale so screens stay visually consistent.
enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 22
    static let xl: CGFloat = 30
}

extension View {
    /// Applies the palette background and status-bar style.
    func screenBackground(_ palette: Palette) -> some View {
        background(palette.background.ignoresSafeArea())
    }
}
