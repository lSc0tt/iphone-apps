// Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import FirebaseFunctions
import SwiftUI

/// What the venue map's tapped-pin card shows about a place on Google Maps, from the map server's
/// /details (mapTiles in firebase/functions/places.js, the same as the placeDetails function).
/// Photo links carry no API key.
struct PlaceDetails: Equatable {
    struct Photo: Equatable, Hashable {
        var url: URL
        var by: String
    }

    var name = ""
    var type = ""
    var address = ""
    var phone = ""
    var website = ""
    var mapsURL = ""
    var rating: Double?
    var ratingCount = 0
    var price = ""
    var openNow: Bool?
    var hours: [String] = []
    var about = ""
    var whatPeopleSay = ""
    /// Kinds of music, worked out from Google's summaries and reviews.
    var music: [String] = []
    /// Who plays there ("Live bands", "DJs", ...), and what the DJs play, worked out the same way.
    var performers: [String] = []
    var djStyles: [String] = []
    var reviews: [Review] = []
    /// The place's main photo (the first one on its Google listing).
    var photos: [Photo] = []

    struct Review: Equatable, Hashable {
        var author: String
        var rating: Int?
        var when: String
        var text: String
    }

    /// Today's line of the weekly hours ("Friday: 5 PM – 2 AM"), without the day.
    var hoursToday: String? {
        let day = Calendar(identifier: .gregorian).component(.weekday, from: Date()) // 1 = Sunday
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        guard let line = hours.first(where: { $0.hasPrefix(names[day - 1]) }) else { return nil }
        return line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func load(id: String) async throws -> PlaceDetails { try await Cache.load("id", id) }

    /// For an unclaimed venue page: the server finds its Google place (once) and returns its details.
    static func load(venueId: String) async throws -> PlaceDetails { try await Cache.load("venueId", venueId) }

    /// Already loaded in the last half hour (so a card opened again shows at once).
    @MainActor static func cached(id: String?, venueId: String?) -> PlaceDetails? {
        if let id { return Cache.peek("id", id) }
        if let venueId { return Cache.peek("venueId", venueId) }
        return nil
    }

    /// Cards loaded this session, in memory only, for half an hour; and one load per place at a time.
    @MainActor private enum Cache {
        static var saved: [String: (details: PlaceDetails, at: Date)] = [:]
        static var loading: [String: Task<PlaceDetails, Error>] = [:]

        static func peek(_ kind: String, _ value: String) -> PlaceDetails? {
            guard let s = saved["\(kind):\(value)"], Date().timeIntervalSince(s.at) < 30 * 60 else { return nil }
            return s.details
        }

        static func load(_ kind: String, _ value: String) async throws -> PlaceDetails {
            let key = "\(kind):\(value)"
            if let hit = peek(kind, value) { return hit }
            if let t = loading[key] { return try await t.value }
            let t = Task { try await PlaceDetails.fetch([kind: value]) }
            loading[key] = t
            defer { loading[key] = nil }
            let d = try await t.value
            saved[key] = (d, Date())
            if saved.count > 200, let oldest = saved.min(by: { $0.value.at < $1.value.at })?.key { saved[oldest] = nil }
            return d
        }
    }

    private static func fetch(_ args: [String: String]) async throws -> PlaceDetails {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        // From the map's server, which is always running, so the card never waits for one to start.
        let d = try await MapServer.details(args)
        var p = PlaceDetails()
        p.name = d["name"] as? String ?? ""
        p.type = d["type"] as? String ?? ""
        p.address = d["address"] as? String ?? ""
        p.phone = d["phone"] as? String ?? ""
        p.website = d["website"] as? String ?? ""
        p.mapsURL = d["mapsURL"] as? String ?? ""
        p.rating = (d["rating"] as? NSNumber)?.doubleValue
        p.ratingCount = (d["ratingCount"] as? NSNumber)?.intValue ?? 0
        p.price = d["price"] as? String ?? ""
        p.openNow = (d["openNow"] as? NSNumber)?.boolValue
        p.hours = d["hours"] as? [String] ?? []
        p.about = d["about"] as? String ?? ""
        p.whatPeopleSay = d["whatPeopleSay"] as? String ?? ""
        p.music = d["music"] as? [String] ?? []
        p.performers = d["performers"] as? [String] ?? []
        p.djStyles = d["djStyles"] as? [String] ?? []
        p.reviews = (d["reviews"] as? [[String: Any]] ?? []).compactMap { rv in
            guard let text = rv["text"] as? String, !text.isEmpty else { return nil }
            return Review(author: rv["author"] as? String ?? "A Google user",
                          rating: (rv["rating"] as? NSNumber)?.intValue,
                          when: rv["when"] as? String ?? "", text: text)
        }
        p.photos = (d["photos"] as? [[String: Any]] ?? []).compactMap { ph in
            guard let s = ph["url"] as? String, let u = URL(string: s) else { return nil }
            return Photo(url: u, by: ph["by"] as? String ?? "")
        }
        return p
    }
}

/// The card that slides up when a pin is tapped, in the Neon Afterhours style
/// (branding/Neon Afterhours Theme Design Board.png): a raised card with the pink glow ring, a cyan
/// status badge, the kind of place in pink capitals, a big white name, outlined chips with a
/// coloured dot, letter-spaced section headings, and a pink button with black text over an
/// outlined one.
struct VenuePinCard: View {
    /// What we already know from the map (the name shows straight away while the rest loads).
    let title: String
    let subtitle: String
    let booked: Bool
    /// A Google place to look up, or nil for an Artist Sphere venue.
    let googleID: String?
    let venue: VenueProfile?
    /// An unclaimed venue page whose Google place the server should find (when googleID is nil).
    var lookupVenueID: String? = nil
    /// Opens the Artist Sphere venue's profile.
    var onOpenVenue: (VenueProfile) -> Void = { _ in }

    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var session: Session
    @State private var details: PlaceDetails?
    @State private var problem: String?
    @State private var showWeek = false
    /// The "Ask to play" form, for an artist asking an Artist Sphere venue for a gig.
    @State private var pitching = false
    /// Asked to book a place that isn't on Artist Sphere: say so, and offer its phone or website.
    @State private var notOnApp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                photos
                header
                if let venue { venueBody(venue) } else { googleBody }
                buttons
                if googleID != nil || lookupVenueID != nil {
                    Text("Place details and photos from Google")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(20)
        }
        .background(Color.raised)
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 24).stroke(Color.glowRing, lineWidth: 1.5).ignoresSafeArea()
        }
        .task(id: googleID ?? lookupVenueID) {
            guard googleID != nil || lookupVenueID != nil else { return }
            problem = nil
            if let hit = await PlaceDetails.cached(id: googleID, venueId: lookupVenueID) { details = hit; return }
            details = nil
            do {
                if let googleID { details = try await PlaceDetails.load(id: googleID) }
                else if let lookupVenueID { details = try await PlaceDetails.load(venueId: lookupVenueID) }
            } catch { problem = error.localizedDescription }
        }
        .sheet(isPresented: $pitching) {
            if let venue { NavigationStack { PitchForm(venue: venue) } }
        }
        .confirmationDialog("\(displayName) isn't on Artist Sphere yet", isPresented: $notOnApp, titleVisibility: .visible) {
            if let u = phoneURL { Button("Call") { openURL(u) } }
            if let u = websiteURL { Button("Website") { openURL(u) } }
            Button("OK", role: .cancel) {}
        } message: {
            Text(phoneURL == nil && websiteURL == nil
                 ? "Booking requests open once the venue joins. Google doesn't list a phone number or website for it."
                 : "Booking requests open once the venue joins. Until then, ask them directly.")
        }
    }

    private var displayName: String { details?.name.isEmpty == false ? details!.name : title }

    // MARK: Photos

    /// One photo: the venue's own picture, or the place's main Google photo.
    private var photo: (url: URL, by: String)? {
        if let venue {
            let first = ([venue.photoURL] + venue.work.compactMap { $0.kind == .video ? nil : $0.url })
                .compactMap { URL(string: $0) }.first { $0.scheme == "https" }
            return first.map { ($0, "") }
        }
        return details?.photos.first.map { ($0.url, $0.by) }
    }

    @ViewBuilder private var photos: some View {
        if let photo {
            AsyncImage(url: photo.url) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color.surface.overlay(ProgressView().tint(Color.brand))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if !photo.by.isEmpty {
                    Text("Photo: \(photo.by)")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        } else if (googleID != nil || lookupVenueID != nil) && details == nil && problem == nil {
            RoundedRectangle(cornerRadius: 16).fill(Color.surface)
                .frame(height: 210)
                .overlay(ProgressView().tint(Color.brand))
        }
    }

    // MARK: Badge, kind, rating, name

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if booked { badge("BOOKED", fill: Color.acidLime) }
                if let open = details?.openNow {
                    if open { badge("OPEN NOW", fill: Color.laserCyan) } else { outlineBadge("CLOSED") }
                }
                Text(kindLine)
                    .font(.footnote.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Color.brand)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let r = details?.rating {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                        Text(String(format: "%.1f", r)).fontWeight(.bold)
                        if let n = details?.ratingCount, n > 0 {
                            Text("(\(n.formatted()))").foregroundStyle(Color.textSecondary)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.brand)
                }
            }
            Text(details?.name.isEmpty == false ? details!.name : title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            let line = details?.address.isEmpty == false ? details!.address : (venue.map { [$0.address, $0.city].filter { !$0.isEmpty }.joined(separator: ", ") } ?? "")
            if !line.isEmpty {
                Text(line).font(.subheadline).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private var kindLine: String {
        let kind = venue?.kind.label ?? details?.type ?? subtitle
        return [kind, details?.price ?? ""].filter { !$0.isEmpty }.joined(separator: " · ").uppercased()
    }

    private func badge(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(.caption.weight(.heavy))
            .tracking(1)
            .foregroundStyle(.black)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
    }

    private func outlineBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.heavy))
            .tracking(1)
            .foregroundStyle(Color.textSecondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.border, lineWidth: 1.5))
    }

    // MARK: Sections

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(2)
            .foregroundStyle(Color.textSecondary.opacity(0.8))
    }

    private func chips(_ items: [String], color: Color) -> some View {
        FlowRow(spacing: 8) {
            ForEach(items, id: \.self) { item in
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(item).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .overlay(Capsule().strokeBorder(color.opacity(0.8), lineWidth: 1.5))
            }
        }
    }

    @ViewBuilder private var googleBody: some View {
        if let problem {
            Text(problem).font(.footnote).foregroundStyle(Color.textSecondary)
        } else if let d = details {
            VStack(alignment: .leading, spacing: 10) {
                section("MUSIC")
                if d.music.isEmpty {
                    Text("Google doesn't say what kind of music plays here yet.")
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                } else {
                    chips(d.music, color: Color.laserCyan)
                    Text("From what Google and its reviewers say about this place.")
                        .font(.caption2).foregroundStyle(Color.textSecondary.opacity(0.7))
                }
            }
            let who = d.performers.map { $0 == "DJs" && !d.djStyles.isEmpty ? "DJs: " + d.djStyles.joined(separator: ", ") : $0 }
            if !who.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    section("WHO PLAYS HERE")
                    chips(who, color: Color.brand)
                }
            }
            if !d.about.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    section("ABOUT")
                    Text(d.about).font(.subheadline).foregroundStyle(.white)
                }
            }
            if !d.whatPeopleSay.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    section("WHAT PEOPLE SAY")
                    Text(d.whatPeopleSay).font(.subheadline).foregroundStyle(Color.textSecondary)
                }
            }
            if !d.reviews.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    section("REVIEWS")
                    ForEach(d.reviews, id: \.self) { review($0) }
                }
            }
            if !d.hours.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    section("HOURS")
                    Button { withAnimation { showWeek.toggle() } } label: {
                        HStack {
                            Text(d.hoursToday.map { "Today: \($0)" } ?? "This week")
                                .font(.subheadline).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: showWeek ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.bold)).foregroundStyle(Color.brand)
                        }
                    }
                    .buttonStyle(.plain)
                    if showWeek {
                        ForEach(d.hours, id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.textSecondary) }
                    }
                }
            }
        }
    }

    /// One Google review: who wrote it, the stars, when, and what they said.
    private func review(_ rv: PlaceDetails.Review) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(rv.author).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if let stars = rv.rating {
                    Text(String(repeating: "★", count: max(0, min(5, stars))))
                        .font(.caption).foregroundStyle(Color.brand)
                }
                Spacer(minLength: 0)
                Text(rv.when).font(.caption).foregroundStyle(Color.textSecondary)
            }
            Text(rv.text).font(.subheadline).foregroundStyle(Color.textSecondary).lineLimit(6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.border, lineWidth: 1))
    }

    @ViewBuilder private func venueBody(_ v: VenueProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            section("MUSIC")
            if v.genres.isEmpty {
                Text("This venue hasn't listed its music yet.").font(.subheadline).foregroundStyle(Color.textSecondary)
            } else {
                chips(v.genres, color: Color.laserCyan)
            }
        }
        if !v.about.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                section("ABOUT")
                Text(v.about).font(.subheadline).foregroundStyle(.white).lineLimit(6)
            }
        }
        let facts = [v.capacity > 0 ? "Holds \(v.capacity)" : "", v.hours, v.typicalPay.isEmpty ? "" : "Pays \(v.typicalPay)"].filter { !$0.isEmpty }
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                section("DETAILS")
                ForEach(facts, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.textSecondary) }
            }
        }
    }

    // MARK: Buttons

    private var phone: String { venue?.phone ?? details?.phone ?? "" }
    private var website: String { venue?.website ?? details?.website ?? "" }

    private var phoneURL: URL? { phone.isEmpty ? nil : URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" }) }
    private var websiteURL: URL? { website.isEmpty ? nil : URL(string: website.hasPrefix("http") ? website : "https://" + website) }

    /// Artists get "Ask to book" on every venue card. An Artist Sphere venue opens the same form as
    /// "Ask to play here" on its page; a place that isn't on the app says so and offers its phone or site.
    private var canAsk: Bool { session.role == .artist }

    private var buttons: some View {
        VStack(spacing: 12) {
            if canAsk {
                primary("Ask to book", icon: "calendar.badge.plus") {
                    if venue != nil { pitching = true } else { notOnApp = true }
                }
            }
            if let venue {
                if canAsk { outline("View venue", icon: "building.2") { onOpenVenue(venue) } }
                else { primary("View venue", icon: "building.2") { onOpenVenue(venue) } }
            } else if let maps = details?.mapsURL, let u = URL(string: maps), !maps.isEmpty {
                if canAsk { outline("Open in Google Maps", icon: "arrow.up.right.square") { openURL(u) } }
                else { primary("Open in Google Maps", icon: "arrow.up.right.square") { openURL(u) } }
            }
            HStack(spacing: 12) {
                if let u = phoneURL { outline("Call", icon: "phone") { openURL(u) } }
                if let u = websiteURL { outline("Website", icon: "safari") { openURL(u) } }
            }
        }
    }

    private func primary(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(Color.onBrand)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.brand, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func outline(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(Color.brand)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.brand, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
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

extension VenueProfile {
    /// Their own picture; for a page made from public listings with none, its Google photo if this
    /// session already loaded it (from its map card or page). Never asks Google itself.
    @MainActor var shownPhotoURL: String {
        if !photoURL.isEmpty || !isUnclaimed { return photoURL }
        return PlaceDetails.cached(id: nil, venueId: id)?.photos.first?.url.absoluteString ?? ""
    }

    /// The Google photo for a page made from public listings with no picture of its own (loading
    /// its Google details if this session hasn't yet); "" for everyone else or if there's none.
    @MainActor func loadGooglePhoto() async -> String {
        guard isUnclaimed, photoURL.isEmpty else { return "" }
        if let hit = PlaceDetails.cached(id: nil, venueId: id) { return hit.photos.first?.url.absoluteString ?? "" }
        return (try? await PlaceDetails.load(venueId: id))?.photos.first?.url.absoluteString ?? ""
    }
}
