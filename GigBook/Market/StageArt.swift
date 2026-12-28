import SwiftUI

// The shared pieces of the v2 design boards (branding/Artist Sphere v2 design boards.pdf): pictures
// with initials and equalizer bars when there's no photo, the live ring, segment pickers, the pink
// sweep and outlined buttons, wristband status tags, chips, rimmed hero cards, ticket stubs and the
// afterglow behind headers.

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

/// Up to two letters for a name ("The Low Horse" → "LH", "Smartbar" → "SM"... one word gives one
/// letter: "S").
func initials(_ name: String) -> String {
    var words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    if words.count > 1, words[0].lowercased() == "the" { words.removeFirst() }
    return words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
}

/// Equalizer bars, the stand-in for a missing photo (v2 design boards, board 2): pink-to-magenta
/// bars with the last one cyan, the same heights for the same name on every device.
struct EqualizerBars: View {
    let seed: String
    var count = 11

    var body: some View {
        GeometryReader { g in
            let heights = Self.heights(seed, count)
            let gap = g.size.width / CGFloat(count) * 0.45
            let bar = (g.size.width - gap * CGFloat(count - 1)) / CGFloat(count)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(heights.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == count - 1 ? AnyShapeStyle(Color.laserCyan)
                              : AnyShapeStyle(LinearGradient(colors: [Color.neonMagenta, Color.brand], startPoint: .top, endPoint: .bottom)))
                        .frame(width: max(1, bar), height: max(bar, g.size.height * heights[i]))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    /// 0.25...1 for each bar, from the name (FNV-1a, then xorshift).
    static func heights(_ seed: String, _ n: Int) -> [CGFloat] {
        var h: UInt32 = 2_166_136_261
        for b in seed.lowercased().utf8 { h ^= UInt32(b); h = h &* 16_777_619 }
        if h == 0 { h = 1 }
        return (0..<n).map { _ in
            h ^= h << 13; h ^= h >> 17; h ^= h << 5
            return 0.25 + CGFloat(h % 1000) / 1000 * 0.75
        }
    }
}

/// A photo, or while there's none, their initials in pink on the raised surface (never an empty
/// pink box), with equalizer bars behind on bigger pictures.
private struct PhotoOrArt: View {
    let url: String
    let name: String
    let size: CGFloat

    var body: some View {
        if let u = URL(string: url), !url.isEmpty {
            AsyncImage(url: u) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                placeholder
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.raised
            if size >= 90 {
                EqualizerBars(seed: name)
                    .padding(.horizontal, size * 0.18)
                    .padding(.vertical, size * 0.22)
                    .opacity(0.55)
            }
            Text(initials(name))
                .font(.custom(Font.DisplayWeight.heavy.rawValue, fixedSize: size * 0.3))
                .foregroundStyle(Color.brandSecondary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
    }
}

/// A round profile picture: their photo, or their initials. `live` adds the cyan ring that means
/// taking bookings right now (v2 design boards, board 2); no ring when they aren't.
struct Avatar: View {
    let url: String
    let name: String
    var size: CGFloat = 56
    var live = false

    var body: some View {
        PhotoOrArt(url: url, name: name, size: size)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                if live {
                    Circle().strokeBorder(Color.laserCyan, lineWidth: max(2, size * 0.05))
                        .padding(-max(3, size * 0.07))
                        .shadow(color: Color.laserCyan.opacity(0.8), radius: size * 0.12)
                } else {
                    Circle().strokeBorder(Color.border, lineWidth: 1)
                }
            }
    }
}

/// A rounded-square picture for list rows (venues, artists, labels): 12 pt corners on small tiles.
struct Thumb: View {
    let url: String
    let name: String
    var size: CGFloat = 58
    /// A pink edge, for a row that's live (booking now, taking demos).
    var highlighted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(12, size * 0.24), style: .continuous)
        PhotoOrArt(url: url, name: name, size: size)
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(highlighted ? Color.brand : Color.border, lineWidth: highlighted ? 1.5 : 1))
    }
}

/// A row of segments to switch between views (v2 design boards): inside a raised pill, the chosen
/// one in the pink sweep with black text.
struct PillPicker<T: Hashable>: View {
    @Binding var selection: T
    let options: [T]
    let label: (T) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = o }
                } label: {
                    Text(label(o))
                        .font(.ui(.subheadline).weight(on ? .bold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(on ? Color.onBrand : Color.textSecondary)
                        .background {
                            if on {
                                Capsule().fill(LinearGradient.sweep)
                                    .shadow(color: Color.brand.opacity(0.45), radius: 8)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.raised, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.border, lineWidth: 1))
    }
}

/// The main button and its partner (v2 design boards, board 2): the main one a full pill in the
/// pink sweep with black text and a soft pink glow (one per screen); the other a pink outline.
struct BrandButtonStyle: ButtonStyle {
    var outline = false
    @Environment(\.isEnabled) private var enabled
    /// `.controlSize(.small)` makes the compact version used inside cards and rows.
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small || controlSize == .mini
        return configuration.label
            .font(.custom("SpaceGrotesk-Bold", size: small ? 14 : 16, relativeTo: small ? .subheadline : .headline))
            .foregroundStyle(outline ? Color.brandSecondary : Color.onBrand)
            .padding(.horizontal, small ? 16 : 22)
            .frame(minHeight: small ? 34 : 50)
            .background {
                if outline {
                    Capsule().strokeBorder(Color.brandSecondary, lineWidth: 1.5)
                } else {
                    Capsule().fill(LinearGradient.sweep)
                        .shadow(color: Color.brand.opacity(enabled ? 0.55 : 0), radius: small ? 8 : 14)
                }
            }
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == BrandButtonStyle {
    static var brand: BrandButtonStyle { BrandButtonStyle() }
    static var brandOutline: BrandButtonStyle { BrandButtonStyle(outline: true) }
}

/// A status tag that reads like a club wristband (v2 design boards, board 2): small mono capitals
/// on a solid colour, black text. Only live status glows.
struct StatusTag: View {
    let text: String
    var color: Color = .laserCyan
    var glow = false
    /// A dot before the text, for live status ("● BOOKING NOW").
    var dot = false

    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(Color.black).frame(width: 5, height: 5) }
            Text(text.uppercased())
                .font(.mono(10.5, .semibold, relativeTo: .caption2))
                .tracking(1)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(color, in: Capsule())
        .shadow(color: glow ? color.opacity(0.75) : .clear, radius: 8)
        .accessibilityElement(children: .combine)
    }
}

/// A chip (filters like "Near me", genres): an outlined pill; the live one ("Booking now") cyan
/// with a glowing dot.
struct Chip: View {
    let text: String
    var on = false
    var live = false

    var body: some View {
        HStack(spacing: 6) {
            if live { Circle().fill(Color.laserCyan).frame(width: 8, height: 8).shadow(color: Color.laserCyan, radius: 4) }
            Text(text).font(.ui(.subheadline).weight(live || on ? .bold : .medium))
        }
        .foregroundStyle(live ? Color.laserCyan : on ? Color.brandSecondary : .white)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(Capsule().strokeBorder(live ? Color.laserCyan : on ? Color.brandSecondary : Color.border, lineWidth: live || on ? 1.5 : 1))
    }
}

extension View {
    /// A hero card (v2 design boards): the raised surface, 20 pt corners, a thin pink, magenta and
    /// cyan rim and a soft pink glow under it. For the one loud thing on a screen.
    func rimCard(cornerRadius: CGFloat = 20, glow: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(Color.raised, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient.rim, lineWidth: 1.5))
            .shadow(color: glow ? Color.brand.opacity(0.35) : .clear, radius: 16, y: 6)
    }

    /// A plain card: the raised surface, 20 pt corners and a thin border.
    func plainCard(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(Color.raised, in: shape)
            .overlay(shape.strokeBorder(Color.border, lineWidth: 1))
    }
}

/// A gig, booking or invoice as a ticket (v2 design boards, board 2): a torn stub on the left with
/// the date in big type, the details on the right, so the app feels like a night out, not a
/// spreadsheet. `content` is the right side.
struct TicketStub<Content: View>: View {
    let date: Date
    /// The stub in the pink sweep (black text) for what's coming up; on the raised surface (pink
    /// text) for the rest.
    var lit = true
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 1) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.mono(11, .semibold, relativeTo: .caption2))
                Text(date.formatted(.dateTime.day(.twoDigits)))
                    .font(.display(30, .black, relativeTo: .title))
                    .minimumScaleFactor(0.7)
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.mono(11, .semibold, relativeTo: .caption2))
            }
            .foregroundStyle(lit ? Color.onBrand : Color.brandSecondary)
            .frame(width: 82)
            .frame(maxHeight: .infinity)
            .background(lit ? AnyShapeStyle(LinearGradient(colors: [Color.brand, Color.neonMagenta], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(Color.surface))
            .overlay(alignment: .trailing) {
                // The perforation between stub and ticket.
                Rectangle()
                    .stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                    .foregroundStyle(lit ? Color.black.opacity(0.35) : Color.border)
                    .frame(width: 1.5)
            }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.raised)
        .clipShape(TicketShape())
        .overlay(TicketShape().stroke(Color.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A rounded ticket with a half-circle notch top and bottom where the stub tears off.
struct TicketShape: Shape {
    var corner: CGFloat = 18
    var notchX: CGFloat = 82
    var notch: CGFloat = 8

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + corner, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + notchX - notch, y: r.minY))
        p.addArc(center: CGPoint(x: r.minX + notchX, y: r.minY), radius: notch, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX - corner, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - corner, y: r.minY + corner), radius: corner, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
        p.addArc(center: CGPoint(x: r.maxX - corner, y: r.maxY - corner), radius: corner, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + notchX + notch, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + notchX, y: r.maxY), radius: notch, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + corner, y: r.maxY - corner), radius: corner, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + corner))
        p.addArc(center: CGPoint(x: r.minX + corner, y: r.minY + corner), radius: corner, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// The orbit drawing for an empty feed (v2 design boards, board 4): two thin rings around a glowing
/// pink center, with a magenta, a cyan and a pink planet on them.
struct OrbitArt: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            ZStack {
                Circle().fill(RadialGradient(colors: [Color.neonMagenta.opacity(0.9), Color.brand.opacity(0.35), .clear],
                                             center: .center, startRadius: 0, endRadius: s * 0.3))
                    .frame(width: s * 0.6, height: s * 0.6)
                Circle().fill(Color.neonMagenta).frame(width: s * 0.16, height: s * 0.16)
                    .shadow(color: Color.neonMagenta, radius: s * 0.08)
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 1).frame(width: s * 0.55, height: s * 0.55)
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 1).frame(width: s, height: s)
                planet(Color.neonMagenta, filled: true, size: s * 0.11)
                    .position(x: c.x + s * 0.5 * cos(-.pi / 2.1), y: c.y + s * 0.5 * sin(-.pi / 2.1))
                planet(Color.laserCyan, filled: false, size: s * 0.17)
                    .position(x: c.x + s * 0.5 * cos(-.pi / 9), y: c.y + s * 0.5 * sin(-.pi / 9))
                planet(Color.brand, filled: false, size: s * 0.16)
                    .position(x: c.x + s * 0.5 * cos(.pi * 0.8), y: c.y + s * 0.5 * sin(.pi * 0.8))
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .accessibilityHidden(true)
    }

    private func planet(_ color: Color, filled: Bool, size: CGFloat) -> some View {
        Circle()
            .fill(filled ? color : Color.raised)
            .overlay(Circle().strokeBorder(color, lineWidth: filled ? 0 : 2))
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.6), radius: 6)
    }
}

/// The logo line (v2 design boards, board 4): ARTIST SPHERE in Unbounded 900, hot pink, with a soft
/// pink glow behind it.
struct Wordmark: View {
    var size: CGFloat = 17

    var body: some View {
        Text("ARTIST SPHERE")
            .font(.display(size, .black, relativeTo: .headline))
            .foregroundStyle(Color.brand)
            .shadow(color: Color.brand.opacity(0.55), radius: 10)
            .lineLimit(1)
            .accessibilityLabel("Artist Sphere")
    }
}

/// The soft light behind headers and posters (v2 design boards, "Afterglow"): pink and magenta
/// glowing out of the top corner, a little cyan from the bottom, on Afterhours black.
struct Afterglow: View {
    var body: some View {
        ZStack {
            Color.afterhours
            RadialGradient(colors: [Color.neonMagenta.opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Color.brand.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 360)
            RadialGradient(colors: [Color.laserCyan.opacity(0.08), .clear], center: .bottomLeading, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A poster card (Discover's first result, an event's poster) in the v2 design boards' style:
/// their photo, or equalizer bars with their initials in big faded type, under a thin pink,
/// magenta and cyan rim with a soft glow. The name in Unbounded, the rest in Space Grotesk.
struct FeatureCard: View {
    let title: String
    var subtitle: String = ""
    var url: String = ""
    var tag: String? = nil
    var tagColor: Color = .laserCyan
    var height: CGFloat = 260
    var titleSize: CGFloat = 24
    var cornerRadius: CGFloat = 20
    /// A pill on the card's right (e.g. "View"). The whole card is what's tapped.
    var action: String? = nil

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let u = URL(string: url), !url.isEmpty {
                    AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { art }
                } else {
                    art
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            LinearGradient(colors: [.clear, Color.afterhours.opacity(0.92)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.display(titleSize, .heavy, relativeTo: .title)).foregroundStyle(.white)
                        .lineLimit(3).minimumScaleFactor(0.7)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if let action {
                    Text(action)
                        .font(.custom("SpaceGrotesk-Bold", size: 15, relativeTo: .subheadline))
                        .foregroundStyle(Color.onBrand)
                        .padding(.horizontal, 22).padding(.vertical, 10)
                        .background(LinearGradient.sweep, in: Capsule())
                        .shadow(color: Color.brand.opacity(0.6), radius: 10)
                }
            }
            .padding(18)
        }
        .overlay(alignment: .topLeading) {
            if let tag {
                StatusTag(text: tag, color: tagColor, glow: tagColor == .laserCyan, dot: tagColor == .laserCyan)
                    .padding(16)
            }
        }
        .frame(height: height)
        .rimCard(cornerRadius: cornerRadius)
        .accessibilityElement(children: .combine)
    }

    /// No photo: equalizer bars and the initials in big faded type, never an empty pink box.
    private var art: some View {
        ZStack(alignment: .bottomLeading) {
            Color.raised
            Text(initials(title))
                .font(.display(height * 0.55, .black, relativeTo: .largeTitle))
                .foregroundStyle(.white.opacity(0.06))
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, 8)
            EqualizerBars(seed: title)
                .frame(width: 150, height: height * 0.42)
                .padding(.leading, 22)
                .padding(.bottom, height * 0.36)
        }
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

    /// Home's top bar: the ARTIST SPHERE wordmark in the middle instead of a title.
    func homeLogoTitle() -> some View {
        navigationTitle("Artist Sphere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Wordmark() }
            }
    }
}
