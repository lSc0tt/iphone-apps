import SwiftUI

/// Artist Sphere's colours. `brand` is the pink of the logo's "A" (#FE0557, sampled from
/// branding/artistsphere-logo-1024.png); the web app's --pink and Android's Pink are the same.
/// Use these instead of system colours like .purple, so every highlight matches the logo.
extension Color {
    static let brand = Color(red: 254 / 255, green: 5 / 255, blue: 87 / 255)
    /// A darker shade of the pink, for the far end of gradients.
    static let brandDark = Color(red: 138 / 255, green: 0, blue: 48 / 255)
}
