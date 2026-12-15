import SwiftUI

/// Artist Sphere's colours. `brand` is the logo's magenta pink (#FE0557, tools/artistsphere-logo.mjs),
/// so the app icon and every highlight are the same colour. The web app's --pink and Android's Pink
/// are the same. Use these instead of system colours like .purple, so every highlight matches.
extension Color {
    static let brand = Color(red: 254 / 255, green: 5 / 255, blue: 87 / 255)
    /// A darker shade of the pink, for the far end of gradients (#A8003A).
    static let brandDark = Color(red: 168 / 255, green: 0, blue: 58 / 255)
}
