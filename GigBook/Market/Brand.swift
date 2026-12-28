import SwiftUI
import UIKit

/// Artist Sphere's colours: the "Neon Afterhours" theme as tuned in the v2 design boards
/// (branding/Artist Sphere v2 design boards.pdf, board 1). Hot pink under black light with a magenta
/// flash, on a black with a hint of plum (the app is always dark). Use these instead of system
/// colours like .purple or .pink, so every highlight matches:
/// - Hot pink: anything you tap (buttons, links, the active tab).
/// - Magenta: hearts, saves, and the end of the pink sweep.
/// - Laser cyan: live status only (Booking now, Taking bookings).
/// - Paid green: money received or confirmed, nothing else. Owed amber: money owed, always with an
///   action next to it.
/// Black text on the pinks: white on hot pink is only 3.4:1.
extension Color {
    // MARK: Pinks, plus the pops

    /// Hot pink (#FF2E93): buttons, links, the logo, toggles, the active tab.
    static let brand = rgb(0xFF2E93)
    /// Pink text (#FF6FB5): pink words on black, so small text stays readable (7.9:1).
    static let brandSecondary = rgb(0xFF6FB5)
    /// Magenta (#FF1FD2): hearts, saves, badges, the end of the sweep.
    static let neonMagenta = rgb(0xFF1FD2)
    /// Laser cyan (#00E5FF): live status only, unread dots, and the venue map's pins.
    static let laserCyan = rgb(0x00E5FF)
    /// Acid lime (#C6FF1A): venue map pins where you have an upcoming booked gig.
    static let acidLime = rgb(0xC6FF1A)
    /// Paid green (#3DFFA2): money received or confirmed. Nothing else.
    static let paidGreen = rgb(0x3DFFA2)
    /// Owed amber (#FFB23D): money owed, with an action next to it.
    static let owedAmber = rgb(0xFFB23D)
    /// Text and icons on pink (#000000): black reads at 6.2:1 on the pink, white only 3.4:1.
    static let onBrand = Color.black
    /// Glow ring (primary at 45%): the edge of a selected or featured card.
    static let glowRing = brand.opacity(0.45)

    // MARK: Backgrounds and text

    /// Afterhours black (#08060A): the page background, black with a hint of plum so pink glows warmer.
    static let afterhours = rgb(0x08060A)
    /// Surface (#120D11): list and form rows.
    static let surface = rgb(0x120D11)
    /// Raised (#1C141A): cards, inputs and the tab bar.
    static let raised = rgb(0x1C141A)
    /// Border (#2E242B): card edges and row dividers.
    static let border = rgb(0x2E242B)
    /// Secondary text (#C9BEC5), a soft pinkish grey. On the few views drawn light on purpose (the
    /// ticket QR card) it falls back to Apple's grey, so it stays readable on white.
    static let textSecondary = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb(0xC9BEC5)) : .secondaryLabel })

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension LinearGradient {
    /// The sweep: hot pink to magenta. Main buttons, the active segment and the active tab.
    static let sweep = LinearGradient(colors: [Color.brand, Color.neonMagenta], startPoint: .leading, endPoint: .trailing)
    /// The old name for the sweep.
    static let brandFade = sweep
    /// The rim: pink, magenta, cyan. Thin borders on hero cards only.
    static let rim = LinearGradient(colors: [Color.brand, Color.neonMagenta, Color.laserCyan], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// Type from the v2 design boards, all three under the SIL Open Font License (GigBook/Fonts):
/// - Headings and the logo: Unbounded 700/800/900, wide, rounded and heavy, like a flyer.
/// - UI text: Space Grotesk 400/500/700, easy to read at 13 to 17 pt with slightly techy letters.
/// - Data (times, prices, set lengths, distances, BPM): IBM Plex Mono 500/600, so numbers line up in
///   columns like a DJ booth readout.
/// Sizes scale with the user's text size, relative to `style`.
extension Font {
    enum DisplayWeight: String {
        case bold = "Unbounded-Bold"
        case heavy = "Unbounded-ExtraBold"
        case black = "Unbounded-Black"
    }

    /// A heading in Unbounded.
    static func display(_ size: CGFloat, _ weight: DisplayWeight = .heavy, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    enum MonoWeight: String {
        case medium = "IBMPlexMono-Medium"
        case semibold = "IBMPlexMono-SemiBold"
    }

    /// Times, money, distances and other readouts in IBM Plex Mono.
    static func mono(_ size: CGFloat, _ weight: MonoWeight = .medium, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    /// The app's text in the board's faces, standing in for Apple's text styles (`.ui(.headline)`
    /// for `.headline`): the big title styles in Unbounded, everything else in Space Grotesk.
    /// `.weight(...)` still works on them.
    static func ui(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle: return .custom(DisplayWeight.heavy.rawValue, size: 30, relativeTo: .largeTitle)
        case .title: return .custom(DisplayWeight.heavy.rawValue, size: 24, relativeTo: .title)
        case .title2: return .custom(DisplayWeight.heavy.rawValue, size: 20, relativeTo: .title2)
        case .title3: return .custom("SpaceGrotesk-Bold", size: 20, relativeTo: .title3)
        case .headline: return .custom("SpaceGrotesk-Bold", size: 17, relativeTo: .headline)
        case .body: return .custom("SpaceGrotesk-Regular", size: 17, relativeTo: .body)
        case .callout: return .custom("SpaceGrotesk-Regular", size: 16, relativeTo: .callout)
        case .subheadline: return .custom("SpaceGrotesk-Regular", size: 15, relativeTo: .subheadline)
        case .footnote: return .custom("SpaceGrotesk-Regular", size: 13, relativeTo: .footnote)
        case .caption: return .custom("SpaceGrotesk-Medium", size: 12, relativeTo: .caption)
        case .caption2: return .custom("SpaceGrotesk-Medium", size: 11, relativeTo: .caption2)
        @unknown default: return .custom("SpaceGrotesk-Regular", size: 17, relativeTo: style)
        }
    }
}

extension UIFont {
    /// The heading face for UIKit (navigation bar titles), scaled for the user's text size.
    static func display(_ size: CGFloat, _ weight: Font.DisplayWeight = .heavy, relativeTo style: UIFont.TextStyle = .title1) -> UIFont {
        let base = UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }

    /// Space Grotesk for UIKit (tab bar labels, segmented controls).
    static func ui(_ size: CGFloat, bold: Bool = false, relativeTo style: UIFont.TextStyle = .body) -> UIFont {
        let base = UIFont(name: bold ? "SpaceGrotesk-Bold" : "SpaceGrotesk-Medium", size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .medium)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }
}
