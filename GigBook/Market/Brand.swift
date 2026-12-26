import SwiftUI
import UIKit

/// Artist Sphere's colours: the "Neon Afterhours" theme (branding/Neon Afterhours Theme Design
/// Board.png). Hot pink under black light with a magenta flash, always on black (the app is always
/// dark). Use these instead of system colours like .purple or .pink, so every highlight matches.
/// Status colours (paid, cancelled, warnings, processing) stay Apple's .green/.red/.orange/.yellow/
/// .blue/.gray. The logo (tools/artistsphere-logo.mjs) uses `brand` too.
extension Color {
    // MARK: Pinks, plus one non-pink pop

    /// Primary pink (#FF2E93): buttons, links, the logo, toggles, the venue map's pins and highways.
    static let brand = rgb(0xFF2E93)
    /// Secondary pink (#FF6FB5): the venue map's Google pins, highlights.
    static let brandSecondary = rgb(0xFF6FB5)
    /// Magenta accent (#FF1FD2): the like heart, badges.
    static let neonMagenta = rgb(0xFF1FD2)
    /// Laser cyan pop (#00E5FF): live badges, unread dots, and the venue map's pins.
    static let laserCyan = rgb(0x00E5FF)
    /// Acid lime (#C6FF1A): venue map pins where you have an upcoming booked gig.
    static let acidLime = rgb(0xC6FF1A)
    /// Text and icons on pink (#000000): black reads at 6.1:1 on the pink, white only 3.5:1.
    static let onBrand = Color.black
    /// Glow ring (primary at 45%): the edge of a selected or featured card.
    static let glowRing = brand.opacity(0.45)

    // MARK: Backgrounds and text

    /// Surface (#0F0B0D): list and form rows.
    static let surface = rgb(0x0F0B0D)
    /// Raised card (#1A1317): cards floating over the background or the map.
    static let raised = rgb(0x1A1317)
    /// Border (#2E272B): card edges and row dividers.
    static let border = rgb(0x2E272B)
    /// Secondary text (#F0BFD8), a pale pink. On the few views drawn light on purpose (the ticket
    /// QR card) it falls back to Apple's grey, so it stays readable on white.
    static let textSecondary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb(0xF0BFD8)) : .secondaryLabel })

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension LinearGradient {
    /// The fade: primary pink to magenta.
    static let brandFade = LinearGradient(colors: [Color.brand, Color.neonMagenta], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Headlines in Archivo Expanded (GigBook/Fonts, OFL licence): the wide, poster-like face from the
/// redesign (branding/redesign/board.png). Body text stays in the system font. Sizes scale with the
/// user's text size, relative to `style`.
extension Font {
    enum DisplayWeight: String {
        case bold = "ArchivoExpanded-Bold"
        case heavy = "ArchivoExpanded-ExtraBold"
        case black = "ArchivoExpanded-Black"
    }

    static func display(_ size: CGFloat, _ weight: DisplayWeight = .heavy, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }
}

extension UIFont {
    /// The same headline face for UIKit (navigation bar titles), scaled for the user's text size.
    static func display(_ size: CGFloat, _ weight: Font.DisplayWeight = .heavy, relativeTo style: UIFont.TextStyle = .title1) -> UIFont {
        let base = UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }
}
