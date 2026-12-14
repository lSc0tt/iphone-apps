import SwiftUI

/// Artist Sphere's colours. `brand` is a neon hot pink (#FF1493), a little pinker and brighter than
/// the logo's own pink. The web app's --pink and Android's Pink are the same. Use these instead of
/// system colours like .purple, so every highlight matches.
extension Color {
    static let brand = Color(red: 255 / 255, green: 20 / 255, blue: 147 / 255)
    /// A darker shade of the pink, for the far end of gradients.
    static let brandDark = Color(red: 160 / 255, green: 0, blue: 92 / 255)
}
