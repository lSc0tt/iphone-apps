import SwiftUI

// The redesign's shared pieces (branding/redesign/board.png): stage-light art for missing photos,
// rounded-square thumbnails, white pill switchers, and the pink and outlined buttons.

extension Color {
    /// A colour from 0xRRGGBB.
    init(rgb hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Soft stage lights on near-black, the same for the same name on every device (StageLights).
struct StageArt: View {
    let seed: String

    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            ZStack {
                Color(rgb: StageLights.background)
                ForEach(Array(StageLights.lights(seed).enumerated()), id: \.offset) { _, l in
                    RadialGradient(colors: [Color(rgb: l.color).opacity(l.opacity), Color(rgb: l.color).opacity(0)],
                                   center: UnitPoint(x: l.x, y: l.y), startRadius: 0, endRadius: l.radius * side)
                        .blendMode(.screen)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A photo, or the stage-light art with the name's first letter while there's none.
private struct PhotoOrArt: View {
    let url: String
    let name: String
    let size: CGFloat

    var body: some View {
        if let u = URL(string: url), !url.isEmpty {
            AsyncImage(url: u) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                StageArt(seed: name)
            }
        } else {
            ZStack {
                StageArt(seed: name)
                Text(String(name.trimmed.prefix(1)).uppercased())
                    .font(.custom(Font.DisplayWeight.heavy.rawValue, fixedSize: size * 0.4))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.35), radius: 4)
            }
        }
    }
}

/// A round profile picture: their photo, or their stage-light art.
struct Avatar: View {
    let url: String
    let name: String
    var size: CGFloat = 56

    var body: some View {
        PhotoOrArt(url: url, name: name, size: size)
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

/// A rounded-square picture for list rows (venues, artists, labels).
struct Thumb: View {
    let url: String
    let name: String
    var size: CGFloat = 58

    var body: some View {
        PhotoOrArt(url: url, name: name, size: size)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// A row of pills to switch between views: the chosen one white with black text.
struct PillPicker<T: Hashable>: View {
    @Binding var selection: T
    let options: [T]
    let label: (T) -> String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { o in
                    let on = o == selection
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selection = o }
                    } label: {
                        Text(label(o))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .foregroundStyle(on ? Color.black : Color.textSecondary)
                            .background(on ? Color.white : Color.raised, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }
}

/// The pink button (black text) and its outlined partner, in the headline face.
struct BrandButtonStyle: ButtonStyle {
    var outline = false
    @Environment(\.isEnabled) private var enabled
    /// `.controlSize(.small)` makes the compact version used inside cards and rows.
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small || controlSize == .mini
        let shape = RoundedRectangle(cornerRadius: small ? 12 : 16, style: .continuous)
        return configuration.label
            .font(.display(small ? 13 : 16, .bold, relativeTo: small ? .subheadline : .headline))
            .foregroundStyle(outline ? Color.brand : Color.onBrand)
            .padding(.horizontal, small ? 14 : 20)
            .frame(minHeight: small ? 34 : 50)
            .background {
                if outline { shape.strokeBorder(Color.brand, lineWidth: 1.5) } else { shape.fill(Color.brand) }
            }
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == BrandButtonStyle {
    static var brand: BrandButtonStyle { BrandButtonStyle() }
    static var brandOutline: BrandButtonStyle { BrandButtonStyle(outline: true) }
}

/// A big picture card with the name over it (Discover's first result, an event's poster): their
/// photo, or their stage-light art, darkening toward the bottom so the words stay readable.
struct FeatureCard: View {
    let title: String
    var subtitle: String = ""
    var url: String = ""
    var tag: String? = nil
    var tagColor: Color = .laserCyan
    var height: CGFloat = 260
    var titleSize: CGFloat = 26
    var cornerRadius: CGFloat = 26

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let u = URL(string: url), !url.isEmpty {
                    AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { StageArt(seed: title) }
                } else {
                    StageArt(seed: title)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                if let tag {
                    Text(tag).font(.caption.weight(.bold)).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tagColor, in: RoundedRectangle(cornerRadius: 7))
                }
                Text(title).font(.display(titleSize, .black, relativeTo: .title)).foregroundStyle(.white)
                    .lineLimit(3).minimumScaleFactor(0.7)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Color.textSecondary).lineLimit(2)
                }
            }
            .padding(18)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A main tab's page: no title across the top (the tab bar already says where you are). The
    /// title is still set, so pages opened from it say it on their back button. `hidden: false`
    /// shows it as usual, for the same screen pushed inside another tab.
    func tabRootTitle(_ title: String, hidden: Bool = true) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(hidden ? .inline : .automatic)
            .toolbar {
                if hidden {
                    ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                }
            }
    }

    /// Home's top bar: the Artist Sphere logo in the middle instead of a title.
    func homeLogoTitle() -> some View {
        navigationTitle("Artist Sphere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Image("Logo").resizable().scaledToFit().frame(height: 36)
                        .accessibilityLabel("Artist Sphere")
                }
            }
    }
}
