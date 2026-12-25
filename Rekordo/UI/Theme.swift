import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(rgb: $0.userInterfaceStyle == .dark ? dark : light) })
    }
    init?(hex: String) {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(uiColor: UIColor(rgb: value))
    }

    static let paper = Color(light: 0xfaf8f5, dark: 0x141311)
    static let canvas = Color(light: 0xefece6, dark: 0x0f0e0c)
    static let surface = Color(light: 0xffffff, dark: 0x1e1c19)
    static let ink = Color(light: 0x191713, dark: 0xf4f1ec)
    static let inkMuted = Color(light: 0x6b665d, dark: 0xaaa49a)
    static let inkSubtle = Color(light: 0xb3ada2, dark: 0x67625a)
    static let accent = Color(light: 0xa2573a, dark: 0xd08a5f)
    static let onAccent = Color(light: 0xffffff, dark: 0x1d120c)
    static let remove = Color(light: 0xc4271c, dark: 0xff7467)
    static let fill = Color.ink.opacity(0.075)
    static let fillStrong = Color.ink.opacity(0.12)
    static let hairline = Color.ink.opacity(0.1)
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255, blue: Double(rgb & 0xff) / 255, alpha: 1)
    }
}

extension Font {
    /// The record face. Titles of records and of screens, nothing else.
    static func record(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font { .custom("Newsreader-Regular", size: size, relativeTo: style) }
    static let screenTitle = Font.record(34, relativeTo: .largeTitle)
    static let recordTitle = Font.record(31, relativeTo: .title)
}

/// The colours one record's page takes from its sleeve.
struct CoverChrome: Equatable {
    var background: Color
    var surface: Color
    var ink: Color
    var muted: Color
    var accent: Color
    var scheme: ColorScheme?

    static let plain = CoverChrome(background: .paper, surface: .surface, ink: .ink, muted: .inkMuted, accent: .accent, scheme: nil)

    /// A dark sleeve makes a dark page whatever the phone is set to; a light one follows it.
    static func of(_ theme: CoverTheme?, night: Bool) -> CoverChrome {
        guard let theme else { return .plain }
        let dark = night || theme.dark
        let accent = accent(theme, dark: dark)
        let base = UIColor(rgb: dark ? 0x141311 : 0xfaf8f5)
        let tint = UIColor(Color(hex: theme.dominantColor) ?? .paper)
        return CoverChrome(background: Color(uiColor: mix(base, tint, dark ? 0.16 : 0.12)), surface: dark ? .white.opacity(0.09) : .white.opacity(0.72),
                           ink: Color(uiColor: UIColor(rgb: dark ? 0xf4f1ec : 0x191713)), muted: Color(uiColor: UIColor(rgb: dark ? 0xaaa49a : 0x6b665d)),
                           accent: accent, scheme: dark ? .dark : .light)
    }

    private static func accent(_ theme: CoverTheme, dark: Bool) -> Color {
        let fallback = Color(uiColor: UIColor(rgb: dark ? 0xd08a5f : 0xa2573a))
        guard let lightness = lightness(theme.accentColor), let color = Color(hex: theme.accentColor) else { return fallback }
        // The accent is also text on this page, so it has to stand well clear of the paper.
        return abs(lightness - (dark ? 0.08 : 0.97)) < (dark ? 0.45 : 0.42) ? fallback : color
    }

    static func lightness(_ hex: String) -> Double? {
        guard hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        func channel(_ raw: UInt32) -> Double { let n = Double(raw) / 255; return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * channel(value >> 16 & 0xff) + 0.7152 * channel(value >> 8 & 0xff) + 0.0722 * channel(value & 0xff)
        return min(1, max(0, (116 * (y > 0.008856 ? cbrt(y) : (903.3 * y + 16) / 116) - 16) / 100))
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ amount: Double) -> UIColor {
        var (r1, g1, b1, r2, g2, b2, x) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &x)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &x)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount, blue: b1 + (b2 - b1) * amount, alpha: 1)
    }
}
