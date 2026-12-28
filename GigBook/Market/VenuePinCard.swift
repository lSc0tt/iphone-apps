// Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import SwiftUI

/// The card that slides up when a map pin is tapped, in the v2 design boards' style: the place's
/// picture (an Artist Sphere venue's photo, or equalizer bars with its initials), wristband status
/// tags, the kind of place in pink mono capitals, the name in Unbounded, outlined chips, and one
/// glowing pink button over outlined ones.
///
/// For a place from the app's saved venue list (`place`), everything shown is already on the
/// phone (name, kind, address, phone, website, Instagram, Facebook), so opening a card costs
/// nothing. "Open in Google Maps" is a plain link to Google Maps' own app or site, which is free.
struct VenuePinCard: View {
    /// What we already know from the map.
    let title: String
    let subtitle: String
    let booked: Bool
    /// An Artist Sphere venue, or nil for a saved place.
    var venue: VenueProfile? = nil
    /// A place from the saved venue list (Resources/venues-us.json), or nil for an Artist Sphere venue.
    var place: NearbyPlace? = nil
    /// Opens the Artist Sphere venue's profile.
    var onOpenVenue: (VenueProfile) -> Void = { _ in }

    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var session: Session
    /// The "Ask to play" form, for an artist asking an Artist Sphere venue for a gig.
    @State private var pitching = false
    /// Asked to book a place that isn't on Artist Sphere: say so, and offer its phone or website.
    @State private var notOnApp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                picture
                header
                if let venue { venueBody(venue) } else if let place { placeBody(place) }
                buttons
                if place != nil {
                    Text("Venue details © OpenStreetMap contributors")
                        .font(.ui(.caption2))
                        .foregroundStyle(Color.textSecondary.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(20)
        }
        .background(Color.raised)
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 28).stroke(Color.glowRing, lineWidth: 1.5).ignoresSafeArea()
        }
        .sheet(isPresented: $pitching) {
            if let venue { NavigationStack { PitchForm(venue: venue) } }
        }
        .confirmationDialog("\(title) isn't on Artist Sphere yet", isPresented: $notOnApp, titleVisibility: .visible) {
            if let u = phoneURL { Button("Call") { openURL(u) } }
            if let u = websiteURL { Button("Website") { openURL(u) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(phoneURL == nil && websiteURL == nil
                 ? "Booking requests open once the venue joins. There's no phone number or website listed for it yet."
                 : "Booking requests open once the venue joins. Until then, ask them directly.")
        }
    }

    // MARK: Picture

    /// An Artist Sphere venue's own picture, else equalizer bars with the initials.
    private var picture: some View {
        let url = venue.flatMap { v in
            ([v.photoURL] + v.work.compactMap { $0.kind == .video ? nil : $0.url })
                .first { URL(string: $0)?.scheme == "https" }
        } ?? ""
        return FeatureCard(title: title, url: url, height: 170, titleSize: 0)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    if booked { StatusTag(text: "Booked", color: .acidLime) }
                    if venue?.isUnclaimed == false { StatusTag(text: "On Artist Sphere", color: .laserCyan, glow: true, dot: true) }
                }
                .padding(14)
            }
    }

    // MARK: Kind, name, address

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text((venue?.kind.label ?? place?.type ?? subtitle).uppercased())
                .font(.mono(12, .semibold, relativeTo: .footnote))
                .tracking(1)
                .foregroundStyle(Color.brandSecondary)
                .lineLimit(1)
            Text(title)
                .font(.display(24, .heavy, relativeTo: .title2))
                .foregroundStyle(.white)
            let line = place?.address ?? venue.map { [$0.address, $0.city].filter { !$0.isEmpty }.joined(separator: ", ") } ?? ""
            if !line.isEmpty {
                Text(line).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
            }
        }
    }

    // MARK: Sections

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.mono(11, .semibold, relativeTo: .caption))
            .tracking(2)
            .foregroundStyle(Color.textSecondary.opacity(0.8))
    }

    private func chips(_ items: [String], color: Color) -> some View {
        FlowRow(spacing: 8) {
            ForEach(items, id: \.self) { item in
                Text(item).font(.ui(.subheadline).weight(.semibold)).foregroundStyle(color)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .overlay(Capsule().strokeBorder(color.opacity(0.8), lineWidth: 1.5))
            }
        }
    }

    /// A saved place: how to reach it, plus a note that it isn't on the app yet.
    @ViewBuilder private func placeBody(_ p: NearbyPlace) -> some View {
        let social = [p.instagram.isEmpty ? "" : "Instagram @\(p.instagram)", p.facebook.isEmpty ? "" : "Facebook"].filter { !$0.isEmpty }
        if !p.phone.isEmpty || !social.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                section("CONTACT")
                if !p.phone.isEmpty { Text(p.phone).font(.mono(15, .medium, relativeTo: .subheadline)) }
                if !social.isEmpty { Text(social.joined(separator: " · ")).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary) }
            }
        }
        Text("Not on Artist Sphere yet. Once they join you can send booking requests here.")
            .font(.ui(.footnote)).foregroundStyle(Color.textSecondary)
    }

    @ViewBuilder private func venueBody(_ v: VenueProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            section("MUSIC")
            if v.genres.isEmpty {
                Text("This venue hasn't listed its music yet.").font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
            } else {
                chips(v.genres, color: Color.laserCyan)
            }
        }
        if !v.about.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                section("ABOUT")
                Text(v.about).font(.ui(.subheadline)).foregroundStyle(.white).lineLimit(6)
            }
        }
        let facts = [v.capacity > 0 ? "Holds \(v.capacity)" : "", v.hours, v.typicalPay.isEmpty ? "" : "Pays \(v.typicalPay)"].filter { !$0.isEmpty }
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                section("DETAILS")
                ForEach(facts, id: \.self) { Text($0).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary) }
            }
        }
    }

    // MARK: Buttons

    private var phone: String { venue?.phone ?? place?.phone ?? "" }
    private var website: String { venue?.website ?? place?.website ?? "" }

    private var phoneURL: URL? { phone.isEmpty ? nil : URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" }) }
    private var websiteURL: URL? { website.isEmpty ? nil : URL(string: website.hasPrefix("http") ? website : "https://" + website) }
    private var instagramURL: URL? { (place?.instagram).flatMap { $0.isEmpty ? nil : URL(string: "https://instagram.com/\($0)") } }

    /// Artists get "Ask to book" on every venue card. An Artist Sphere venue opens the same form as
    /// "Ask to play here" on its page; a place that isn't on the app says so and offers its phone or site.
    private var canAsk: Bool { session.role == .artist }

    private var buttons: some View {
        VStack(spacing: 12) {
            if canAsk {
                Button { if venue != nil { pitching = true } else { notOnApp = true } } label: {
                    Label("Ask to book", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.brand)
            }
            if let venue {
                Button { onOpenVenue(venue) } label: { Label("View venue", systemImage: "building.2").frame(maxWidth: .infinity) }
                    .buttonStyle(canAsk ? BrandButtonStyle(outline: true) : BrandButtonStyle())
            } else if let u = place?.mapsURL {
                Button { openURL(u) } label: { Label("Open in Google Maps", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity) }
                    .buttonStyle(canAsk ? BrandButtonStyle(outline: true) : BrandButtonStyle())
            }
            HStack(spacing: 12) {
                if let u = phoneURL { outline("Call", icon: "phone") { openURL(u) } }
                if let u = websiteURL { outline("Website", icon: "safari") { openURL(u) } }
                if let u = instagramURL { outline("Instagram", icon: "camera") { openURL(u) } }
            }
        }
    }

    private func outline(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.8)
        }
        .buttonStyle(.brandOutline)
    }
}

/// Lays chips out left to right, wrapping onto new lines.
private struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
