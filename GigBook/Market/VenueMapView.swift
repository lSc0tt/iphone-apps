import FirebaseAppCheck
import FirebaseAuth
import MapKit
import SwiftData
import SwiftUI

/// Discover's venue map: a black Google street map (street names, towns, parks, roads in hot pink, no
/// red, none of Google's own business icons) showing only the kinds of places artists play. It's
/// always black and pink, cards included, whether the phone is in light or dark mode:
/// - Artist Sphere venues and every bar, club, music venue, theater and event space in the app's
///   saved venue list (Resources/venues-us.json, from OpenStreetMap): cyan pins (acid lime where
///   you have a booked gig; see MapPinView).
/// - Zoomed out wider than a city, only Artist Sphere venues; the saved places appear once you zoom in.
/// Tap a pin for its card. Pinch, drag, double-tap or scroll to zoom.
///
/// The places are saved in the app, so the map never searches online (no Places API cost). The map
/// pictures are Google roadmap tiles in the "venues" style, through the mapTiles Cloud Function
/// (firebase/functions/places.js), so no Google key is in the app; MapKit only does the gestures and
/// pins, its own Apple map hidden under the tiles. The app never reads the phone's GPS.
struct VenueMapView: View {
    let venues: [VenueProfile]
    /// The person's city, to start the map there.
    let city: String

    @State private var selection: String?
    /// The Artist Sphere venue to open from the tapped-pin card.
    @State private var openVenue: VenueProfile?
    @State private var focus: MapFocus?
    @State private var placed = false
    @State private var credit = ""
    @State private var message: String?
    /// Every saved place (the whole US), read once from the app's venue list.
    @State private var places: [NearbyPlace] = []
    @State private var loading = true
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var session: Session
    /// The gig tracker, for gigs booked outside Artist Sphere.
    @Query private var gigs: [Gig]

    /// Which venue is which saved place, worked out once each time the venues or places change
    /// (not on every redraw: with thousands of places that made the map lag).
    @State private var index = MapIndex()

    /// Artist Sphere venues with a pin (claimed ones, and unclaimed pages made from public listings).
    private var pinned: [VenueProfile] { index.pinned }
    /// Saved places that aren't already on the map as an Artist Sphere venue.
    private var unlisted: [NearbyPlace] { index.unlisted }

    /// Every pin, made once each time the venues, places or booked gigs change, not on every redraw
    /// (the map redraws on every tap).
    @State private var pinSet = PinSet()
    /// Counts rebuilds, so only the newest one's result is kept.
    @State private var generation = 0

    private func rebuildIndex() { rebuild() }
    private func rebuildPins() { rebuild() }

    /// Matching venues to saved places and making the pins happens off the main thread: with the whole
    /// US saved, it would make the map hitch otherwise.
    /// Always from scratch (still quick, in the background), so a newer rebuild never uses an older match.
    private func rebuild() {
        generation += 1
        let gen = generation
        let venues = venues, places = places, ids = bookedVenueIDs, spots = bookedGigSpots
        Task.detached(priority: .userInitiated) {
            let idx = MapIndex(venues: venues, places: places)
            let set = PinSet(version: gen, pins: Self.makePins(idx, ids: ids, spots: spots))
            await MainActor.run {
                guard gen == generation else { return } // a newer rebuild started meanwhile
                index = idx
                pinSet = set
            }
        }
    }

    /// A name boiled down for matching ("The Basement East" and "Basement East" match).
    nonisolated private static func key(_ s: String) -> String {
        var t = s.lowercased()
        if t.hasPrefix("the ") { t.removeFirst(4) }
        return t.filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Booked venues (acid lime pins)

    /// Artist Sphere venues you have an upcoming booking with (accepted, not cancelled, not past).
    private var bookedVenueIDs: Set<String> {
        guard let me = session.uid else { return [] }
        let today = Calendar.current.startOfDay(for: Date())
        return Set(bookings.all
            .filter { $0.status == .accepted && $0.date >= today && ($0.artistId == me || $0.venueId == me) }
            .map(\.venueId))
    }

    /// Upcoming confirmed gigs in the gig tracker that have a place on the map, including ones booked
    /// outside Artist Sphere.
    private var bookedGigSpots: [(key: String, at: CLLocation)] {
        let today = Calendar.current.startOfDay(for: Date())
        return gigs.compactMap { g in
            guard g.status == .confirmed, g.date >= today, let c = g.coordinate else { return nil }
            return (Self.key(g.venueName), CLLocation(latitude: c.latitude, longitude: c.longitude))
        }
    }

    /// A place counts as booked when an upcoming gig is there: a similar name within about 160 m, or
    /// any gig within 40 m.
    nonisolated private static func hasBookedGig(name: String, latitude: Double, longitude: Double, spots: [(key: String, at: CLLocation)]) -> Bool {
        let k = Self.key(name)
        let at = CLLocation(latitude: latitude, longitude: longitude)
        return spots.contains { s in
            let d = at.distance(from: s.at)
            if d < 40 { return true }
            return d < 160 && !k.isEmpty && !s.key.isEmpty && (k.contains(s.key) || s.key.contains(k))
        }
    }

    /// Changes when a booking or a gig in the tracker would turn a pin lime (or back).
    private var bookedSignature: [String] {
        bookedVenueIDs.sorted() + bookedGigSpots.map { "\($0.key)@\($0.at.coordinate.latitude),\($0.at.coordinate.longitude)" }
    }

    nonisolated private static func makePins(_ index: MapIndex, ids: Set<String>, spots: [(key: String, at: CLLocation)]) -> [MapPin] {
        index.pinned.map { v in
            MapPin(venue: v, booked: ids.contains(v.id) || hasBookedGig(name: v.name, latitude: v.latitude!, longitude: v.longitude!, spots: spots))
        } + index.unlisted.map { p in
            MapPin(place: p, booked: hasBookedGig(name: p.name, latitude: p.latitude, longitude: p.longitude, spots: spots))
        }
    }

    var body: some View {
        VenueMapKit(pins: pinSet, focus: focus, selection: $selection, credit: $credit, message: $message)
        .overlay(alignment: .top) {
            if let message {
                Text(message).font(.ui(.footnote)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 10)
            } else if loading {
                ProgressView()
                    .tint(Color.brand)
                    .padding(8)
                    .background(.black.opacity(0.85), in: Circle())
                    .overlay(Circle().strokeBorder(Color.brand.opacity(0.6), lineWidth: 1))
                    .padding(.top, 10)
            }
        }
        .overlay(alignment: .bottom) { attribution }
        // Tapping a pin opens its card (VenuePinCard). Half height so the map stays usable above
        // it; tapping another pin switches the card.
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            placeCard
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.raised)
                .presentationCornerRadius(28)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .environment(\.colorScheme, .dark)
                .tint(Color.brand)
        }
        .navigationDestination(isPresented: Binding(get: { openVenue != nil }, set: { if !$0 { openVenue = nil } })) {
            if let v = openVenue { VenueProfileView(venue: v) }
        }
        .background(Color.black)
        // Dark whatever the phone's light/dark setting: the cards, their text and buttons.
        .environment(\.colorScheme, .dark)
        .tint(Color.brand)
        .task(id: venues.isEmpty) { await placeOnce() }
        .task {
            // The saved venue list: read once per launch, in the background, then kept in memory.
            let all = await NearbyPlace.all()
            places = all
            loading = false
            if all.isEmpty { message = "Couldn't load the venue list." }
        }
        .onAppear { rebuildIndex() }
        .onChange(of: venues) { rebuildIndex() }
        .onChange(of: places.count) { rebuildIndex() }
        .onChange(of: bookedSignature) { rebuildPins() }
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            message = nil
        }
    }

    // MARK: The tapped pin, and the map credit

    @ViewBuilder private var placeCard: some View {
        let pin = selection.flatMap { pinSet.byKey[$0] }
        if let s = selection, let pin, let v = pin.venue {
            VenuePinCard(title: v.name, subtitle: v.kind.label, booked: pin.booked, venue: v) { venue in
                selection = nil
                openVenue = venue
            }
            .id(s)
        } else if let s = selection, let pin, let p = pin.place {
            VenuePinCard(title: p.name, subtitle: p.type, booked: pin.booked, place: p) { venue in
                selection = nil
                openVenue = venue
            }
            .id(s)
        }
    }

    /// Google's logo and data credit, bottom left and never covered (Map Tiles API policies), and
    /// credit for the venue list (OpenStreetMap's license asks for it wherever its data is shown).
    private var attribution: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image("GoogleMapsLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 16)
                .accessibilityLabel("Google Maps")
            VStack(alignment: .leading, spacing: 2) {
                if !credit.isEmpty { note(credit) }
                note("Venues © OpenStreetMap contributors")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10).padding(.bottom, 6)
        .allowsHitTesting(false)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Color(white: 0.85))
            .lineLimit(1)
            .padding(.horizontal, 4)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
    }

    // MARK: Where the map starts

    /// Start where the person is: their city's venues, else the city itself, else every venue.
    @MainActor private func placeOnce() async {
        guard !placed else { return }
        // Every venue with a spot (not `pinned`, which is worked out in the background and may not be ready).
        let pinned = venues.filter { $0.latitude != nil && $0.longitude != nil }
        let here = city.trimmingCharacters(in: .whitespaces).lowercased()
        let local = here.isEmpty ? [] : pinned.filter { $0.city.trimmingCharacters(in: .whitespaces).lowercased() == here }
        if !local.isEmpty {
            focus = MapFocus(around: local.map(\.coordinate))
        } else if !here.isEmpty, let spot = try? await CLGeocoder().geocodeAddressString(city).first?.location?.coordinate {
            focus = MapFocus(around: [spot], minimumMeters: 16000)
        } else if !pinned.isEmpty {
            focus = MapFocus(around: pinned.map(\.coordinate))
        } else if venues.isEmpty {
            return // Still loading; try again when the venues arrive.
        }
        placed = true
    }
}

private extension View {
    /// A tapped pin's card: a raised card with the pink glow ring.
    func mapCard() -> some View {
        background(Color.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.glowRing, lineWidth: 1.5))
            .shadow(color: Color.glowRing, radius: 10)
    }
}

private extension VenueProfile {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude ?? 0, longitude: longitude ?? 0) }
}

/// A bar, club, theater, live music venue or event space (maybe not on Artist Sphere), from the venue
/// list saved in the app (Resources/venues-us.json, made from OpenStreetMap by tools/osm-venues.mjs).
/// Nothing is looked up online, so the map costs nothing however much it's used.
struct NearbyPlace: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    /// "Bar", "Live music venue", "Night club"...
    var type: String
    var latitude: Double
    var longitude: Double
    var street = ""
    var city = ""
    var state = ""
    var phone = ""
    var website = ""
    var instagram = ""
    var facebook = ""

    var address: String { [street, city, state].filter { !$0.isEmpty }.joined(separator: ", ") }

    /// Every place in the saved list, read once (in the background) and kept in memory.
    static func all() async -> [NearbyPlace] { await LocalVenues.shared.places() }
}

extension VenueProfile {
    /// A venue page for a place from the saved venue list that isn't on Artist Sphere, so every pin's
    /// "View venue" opens a page (with the map under About) instead of leaving the app. It's only
    /// made on the phone, never saved; it shows as unclaimed (no follow, message or request buttons).
    init(place p: NearbyPlace) {
        self.init()
        id = Self.listPrefix + p.id
        name = p.name
        kind = Self.kind(forListType: p.type)
        address = p.street
        city = p.city
        latitude = p.latitude
        longitude = p.longitude
        phone = p.phone
        website = p.website
        instagram = p.instagram
        unclaimed = true
    }

    static let listPrefix = "list:"
    /// Made from the saved venue list on the phone: no account, nothing to report or block.
    var isFromList: Bool { id.hasPrefix(Self.listPrefix) }

    /// The saved list's kinds of place (TYPES in tools/osm-venues.mjs) as the app's venue types.
    static func kind(forListType t: String) -> VenueKind {
        switch t {
        case "Night club", "Dance hall": return .club
        case "Theater", "Concert hall", "Comedy club": return .theater
        case "Live music venue", "Event venue", "Live music": return .eventSpace
        case "Brewery": return .brewery
        case "Restaurant · Live music", "Cafe · Live music": return .restaurant
        default: return .bar // Bar, Pub, Beer garden, Karaoke
        }
    }
}

/// Reads Resources/venues-us.json once. Format: tools/osm-venues.mjs.
actor LocalVenues {
    static let shared = LocalVenues()
    private var loaded: [NearbyPlace]?

    func places() -> [NearbyPlace] {
        if let loaded { return loaded }
        var out: [NearbyPlace] = []
        if let url = Bundle.main.url(forResource: "venues-us", withExtension: "json"),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rows = json["rows"] as? [[Any]] {
            let types = json["types"] as? [String] ?? []
            out.reserveCapacity(rows.count)
            for r in rows where r.count >= 5 {
                func s(_ i: Int) -> String { i < r.count ? (r[i] as? String ?? "") : "" }
                guard let lat = (r[2] as? NSNumber)?.doubleValue, let lon = (r[3] as? NSNumber)?.doubleValue else { continue }
                let t = (r[4] as? NSNumber)?.intValue ?? -1
                out.append(NearbyPlace(id: s(0), name: s(1), type: types.indices.contains(t) ? types[t] : "",
                                       latitude: lat, longitude: lon, street: s(5), city: s(6), state: s(7),
                                       phone: s(8), website: s(9), instagram: s(10), facebook: s(11)))
            }
        }
        loaded = out
        return out
    }
}

/// Which Artist Sphere venue is which saved place, worked out in one pass. Places are bucketed by
/// about a kilometre, so each venue only looks at the places near it.
struct MapIndex {
    /// Every Artist Sphere venue with a spot on the map.
    var pinned: [VenueProfile] = []
    /// Saved places that aren't already on the map as an Artist Sphere venue.
    var unlisted: [NearbyPlace] = []

    init() {}

    init(venues: [VenueProfile], places: [NearbyPlace]) {
        struct Cell: Hashable { let x: Int, y: Int }
        func cell(_ lat: Double, _ lon: Double) -> Cell { Cell(x: Int(floor(lon * 100)), y: Int(floor(lat * 100))) }
        let keys = places.map { Self.key($0.name) }
        var grid: [Cell: [Int]] = [:]
        for (i, p) in places.enumerated() { grid[cell(p.latitude, p.longitude), default: []].append(i) }
        func near(_ lat: Double, _ lon: Double) -> [Int] {
            let c = cell(lat, lon)
            return (-1...1).flatMap { dy in (-1...1).flatMap { dx in grid[Cell(x: c.x + dx, y: c.y + dy)] ?? [] } }
        }
        func meters(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
            let dLat = (b.0 - a.0) * 111_000, dLon = (b.1 - a.1) * 111_000 * cos(a.0 * .pi / 180)
            return (dLat * dLat + dLon * dLon).squareRoot()
        }
        var listed = Set<Int>() // places already shown as an Artist Sphere venue's pin
        for v in venues {
            guard let lat = v.latitude, let lon = v.longitude else { continue }
            let vk = Self.key(v.name)
            pinned.append(v)
            // A similar name nearby is the same place (Android's MapMath.withoutListed): within about
            // 160 m, or 1 km for an unclaimed page (its spot comes from its address, which can be off).
            let reach: Double = v.isUnclaimed ? 1000 : 160
            let minLetters = v.isUnclaimed ? 4 : 1
            for i in near(lat, lon) where keys[i].count >= minLetters && vk.count >= minLetters && (keys[i].contains(vk) || vk.contains(keys[i])) {
                if meters((lat, lon), (places[i].latitude, places[i].longitude)) < reach { listed.insert(i) }
            }
        }
        unlisted = places.indices.filter { !listed.contains($0) }.map { places[$0] }
    }

    /// A name boiled down for matching ("The Basement East" and "Basement East" match).
    static func key(_ s: String) -> String {
        var t = s.lowercased()
        if t.hasPrefix("the ") { t.removeFirst(4) }
        return t.filter { $0.isLetter || $0.isNumber }
    }
}

/// Somewhere to move the map to, once.
struct MapFocus: Equatable {
    let id = UUID()
    let rect: MKMapRect

    /// The smallest area holding all these points, at least `minimumMeters` across so one venue isn't
    /// zoomed in to the street.
    init(around points: [CLLocationCoordinate2D], minimumMeters: Double = 5000) {
        var r = MKMapRect.null
        for c in points {
            let p = MKMapPoint(c)
            r = r.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0))
        }
        let side = minimumMeters * MKMapPointsPerMeterAtLatitude(points.first?.latitude ?? 0)
        if r.width < side { r = r.insetBy(dx: -(side - r.width) / 2, dy: 0) }
        if r.height < side { r = r.insetBy(dx: 0, dy: -(side - r.height) / 2) }
        rect = r
    }

    static func == (a: MapFocus, b: MapFocus) -> Bool { a.id == b.id }
}

// MARK: Pins

/// One pin: an Artist Sphere venue ("as:<id>") or a saved place ("g:<id>").
private final class MapPin: NSObject, MKAnnotation {
    let key: String
    let venue: VenueProfile?
    let place: NearbyPlace?
    var isArtistSphere: Bool { venue != nil }
    /// You have an upcoming booked gig here: an acid lime pin.
    let booked: Bool
    let coordinate: CLLocationCoordinate2D
    /// Where it sits on the flat map, worked out once for drawing.
    let point: MKMapPoint
    let title: String?
    let subtitle: String?

    init(venue v: VenueProfile, booked: Bool) {
        key = "as:\(v.id)"
        venue = v
        place = nil
        self.booked = booked
        coordinate = v.coordinate
        point = MKMapPoint(coordinate)
        title = v.name
        subtitle = ((booked ? ["Booked"] : []) + ["On Artist Sphere", v.kind.label]).joined(separator: " · ")
    }

    init(place p: NearbyPlace, booked: Bool) {
        key = "g:\(p.id)"
        venue = nil
        place = p
        self.booked = booked
        coordinate = CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
        point = MKMapPoint(coordinate)
        title = p.name
        let line = ((booked ? ["Booked"] : []) + [p.type]).filter { !$0.isEmpty }.joined(separator: " · ")
        subtitle = line.isEmpty ? nil : line
    }

    /// Drawn bottom to top: saved places, then Artist Sphere venues, then booked ones.
    var layer: Int { booked ? 2 : (isArtistSphere ? 1 : 0) }

    /// Changes when the pin needs redrawing (moved or recoloured).
    var fingerprint: String { "\(key)|\(booked)|\(coordinate.latitude)|\(coordinate.longitude)" }
}

/// Every pin, in drawing order, with a lookup by key and by area.
private struct PinSet {
    var version = 0
    var pins: [MapPin] = []
    var byKey: [String: MapPin] = [:]
    var grid = PinGrid()
    /// Only the pins shown zoomed out wider than a city (Artist Sphere venues and booked ones), so
    /// drawing the wide map doesn't look through every saved bar and club in the country.
    var wideGrid = PinGrid()

    init() {}

    init(version: Int, pins: [MapPin]) {
        self.version = version
        self.pins = pins.enumerated().sorted { ($0.element.layer, $0.offset) < ($1.element.layer, $1.offset) }.map(\.element)
        byKey = Dictionary(pins.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        grid = PinGrid(self.pins)
        wideGrid = PinGrid(self.pins.filter { $0.isArtistSphere || $0.booked })
    }

    /// The pins to draw or tap at this zoom.
    func grid(wide: Bool) -> PinGrid { wide ? wideGrid : grid }
}

/// The pins bucketed into squares of about 10 km, so drawing a part of the map only looks at the
/// pins there (the whole US is tens of thousands of pins).
private struct PinGrid {
    private static let size = 65_536.0 // map points (the world is 268 million across)
    private var buckets: [Int: [MapPin]] = [:]
    private var all: [MapPin] = []

    init() {}

    init(_ pins: [MapPin]) {
        all = pins
        for p in pins { buckets[Self.key(Int(p.point.x / Self.size), Int(p.point.y / Self.size)), default: []].append(p) }
    }

    private static func key(_ x: Int, _ y: Int) -> Int { x &* 1_000_003 &+ y }

    /// The pins inside a part of the map.
    func pins(in r: MKMapRect) -> [MapPin] {
        let x0 = max(0, Int(r.minX / Self.size)), x1 = max(0, Int(r.maxX / Self.size))
        let y0 = max(0, Int(r.minY / Self.size)), y1 = max(0, Int(r.maxY / Self.size))
        if (x1 - x0 + 1) * (y1 - y0 + 1) > 20_000 { return all.filter { r.contains($0.point) } }
        var out: [MapPin] = []
        for x in x0...max(x0, x1) {
            for y in y0...max(y0, y1) {
                if let b = buckets[Self.key(x, y)] { out.append(contentsOf: b.lazy.filter { r.contains($0.point) }) }
            }
        }
        return out
    }
}

/// Zoomed out, pins close together are shown as one bubble with how many there are. Pins are
/// grouped by fixed squares of the map at each zoom level, so the drawing (in tiles) and the tap
/// handling always agree on the groups.
private enum Clusters {
    /// Closer than this (map points per screen point, about zoom 14), every pin is shown on its own.
    static let fromUnit = 64.0
    /// Wider than this (map points per screen point, about zoom 9, a metro area across), the saved
    /// bars and clubs aren't drawn, only Artist Sphere venues, so the country isn't one cyan blob.
    static let citywide = 2048.0
    /// One group's square, in screen points.
    static let cellPoints = 56.0

    struct Group {
        var count = 0
        var sumX = 0.0, sumY = 0.0
        var bounds = MKMapRect.null
        var first: MapPin
        var booked = false
        var center: MKMapPoint { MKMapPoint(x: sumX / Double(count), y: sumY / Double(count)) }
        /// The bubble's radius in screen points: bigger for more pins.
        var radius: Double { count == 1 ? 10 : 13 + min(10, 3.2 * log10(Double(count))) }
    }

    /// Map points per screen point, snapped to the zoom levels MapKit draws tiles at.
    static func unit(_ raw: Double) -> Double { pow(2, log2(max(raw, 1e-9)).rounded()) }

    /// The groups whose bubble could show inside `rect`.
    static func groups(_ grid: PinGrid, in rect: MKMapRect, unit: Double) -> [Group] {
        let cell = cellPoints * unit
        let reach = rect.insetBy(dx: -30 * unit, dy: -30 * unit)
        // Whole squares only, so every group has all its pins.
        let x0 = floor(reach.minX / cell) * cell, y0 = floor(reach.minY / cell) * cell
        let x1 = ceil(reach.maxX / cell) * cell, y1 = ceil(reach.maxY / cell) * cell
        var byCell: [Int: Group] = [:]
        for p in grid.pins(in: MKMapRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)) {
            let k = Int(p.point.x / cell) &* 1_000_003 &+ Int(p.point.y / cell)
            var g = byCell[k] ?? Group(first: p)
            g.count += 1
            g.sumX += p.point.x
            g.sumY += p.point.y
            g.bounds = g.bounds.union(MKMapRect(x: p.point.x, y: p.point.y, width: 0, height: 0))
            g.booked = g.booked || p.booked
            byCell[k] = g
        }
        return byCell.values.filter { reach.contains($0.center) }
    }
}

/// The pins, from branding/Neon Afterhours map pins.png and the v2 design boards: dots in the theme's
/// pop colours, each with a black ring:
/// - Every venue (Artist Sphere or saved place): laser cyan (#00E5FF) with a white centre.
/// - Venues you have an upcoming booked gig at: acid lime (#C6FF1A).
/// - The tapped pin: bigger, with a white ring, a black centre and a soft glow of its colour.
/// - Zoomed out: hot pink bubbles with a count in black (black on pink reads far better than white).
///
/// The dots are all drawn into one layer over the map (PinLayer) instead of one view per pin: with
/// thousands of pins on screen, MapKit moving a view for each one on every frame made panning and
/// zooming stutter. Taps are matched to the nearest dot (VenueMapKit.Coordinator.tapped), and only
/// the tapped pin is a real view (MapPinView).
private final class PinLayer: NSObject, MKOverlay {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world

    func intersects(_ mapRect: MKMapRect) -> Bool { true }
}

private final class PinLayerRenderer: MKOverlayRenderer {
    private static let cyan = UIColor(Color.laserCyan).cgColor
    private static let lime = UIColor(Color.acidLime).cgColor
    private static let pink = UIColor(Color.brand).cgColor
    private static let glow = UIColor(Color.brand).withAlphaComponent(0.28).cgColor
    private static let black = UIColor.black.cgColor
    private static let white = UIColor.white.cgColor

    private let lock = NSLock()
    private var stored = PinSet()

    /// Set on the main thread; read by MapKit's drawing threads.
    var pins: PinSet {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let unit = 1 / Double(zoomScale) // one screen point, in map points
        let pins = self.pins
        func circle(_ c: CGPoint, _ r: Double, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: c.x - r * unit, y: c.y - r * unit, width: 2 * r * unit, height: 2 * r * unit))
        }
        func dot(_ c: CGPoint, booked: Bool) {
            circle(c, 10, Self.black)
            circle(c, 7.5, booked ? Self.lime : Self.cyan)
            circle(c, 3, Self.white)
        }

        // Like the map always was: every pin as a dot. Zoomed out wider than a city, only Artist
        // Sphere venues (profiles) and booked ones; the saved bars and clubs come in once you're
        // looking at a city.
        let wide = Clusters.unit(unit) > Clusters.citywide
        for pin in pins.grid(wide: wide).pins(in: mapRect.insetBy(dx: -12 * unit, dy: -12 * unit)) {
            dot(point(for: pin.point), booked: pin.booked)
        }
    }

    /// "8", "120", "1.2k".
    static func short(_ n: Int) -> String {
        n < 1000 ? "\(n)" : String(format: n < 10_000 ? "%.1fk" : "%.0fk", Double(n) / 1000)
    }

    private func label(_ text: String, at c: CGPoint, unit: Double, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: c.x, y: c.y)
        context.scaleBy(x: unit, y: unit) // draw in screen points from here
        UIGraphicsPushContext(context)
        let s = NSAttributedString(string: text, attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .heavy),
            .foregroundColor: UIColor.black,
        ])
        let size = s.size()
        s.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        UIGraphicsPopContext()
        context.restoreGState()
    }
}

/// The tapped pin, drawn over the dot layer. Taps go through it to the map.
private final class MapPinView: MKAnnotationView {
    static let reuseID = "pin"

    private static let cyan = UIColor(Color.laserCyan)
    private static let lime = UIColor(Color.acidLime)
    private static let venueSelectedImage = selectedDot(cyan)
    private static let bookedSelectedImage = selectedDot(lime)

    /// The tapped pin: a soft glow, a black outline, a white ring, the colour, a black centre.
    private static func selectedDot(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 46, height: 46)).image { ctx in
            let c = CGPoint(x: 23, y: 23)
            circle(ctx.cgContext, c, 23, color.withAlphaComponent(0.22))
            circle(ctx.cgContext, c, 16, .black)
            circle(ctx.cgContext, c, 14, .white)
            circle(ctx.cgContext, c, 10, color)
            circle(ctx.cgContext, c, 4, .black)
        }
    }

    private static func circle(_ g: CGContext, _ c: CGPoint, _ r: CGFloat, _ color: UIColor) {
        g.setFillColor(color.cgColor)
        g.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false // Tapping opens the place's card (VenuePinCard) instead.
        isUserInteractionEnabled = false // VenueMapKit.Coordinator.tapped handles taps.
        configure()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }

    private func configure() {
        let booked = (annotation as? MapPin)?.booked ?? false
        image = booked ? Self.bookedSelectedImage : Self.venueSelectedImage
        centerOffset = .zero // The dot's centre sits on the spot.
        displayPriority = .required
        zPriority = .max
        collisionMode = .none
    }
}

// MARK: The map itself

/// Google's black-and-pink tiles over MapKit (which does the gestures and pins; its own map is
/// hidden under the tiles).
private struct VenueMapKit: UIViewRepresentable {
    let pins: PinSet
    let focus: MapFocus?
    @Binding var selection: String?
    @Binding var credit: String
    @Binding var message: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.backgroundColor = .black
        // Nothing but Google's tiles and the pins.
        map.pointOfInterestFilter = .excludingAll
        map.showsBuildings = false
        map.showsTraffic = false
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 250, maxCenterCoordinateDistance: 12_000_000)
        // Lifts MapKit's own Legal link above Google's logo, which has to stay uncovered.
        map.layoutMargins.bottom = 40
        map.register(MapPinView.self, forAnnotationViewWithReuseIdentifier: MapPinView.reuseID)

        let tiles = GoogleTileOverlay()
        tiles.onFail = { [weak coordinator = context.coordinator] in
            coordinator?.parent.message = "The map isn't loading right now. Check your connection."
        }
        map.addOverlay(tiles, level: .aboveLabels)
        map.addOverlay(context.coordinator.layer, level: .aboveLabels) // the dots, over the tiles

        // Taps pick the nearest dot or bubble. It runs alongside MapKit's own gestures.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)

        // The whole US until placeOnce moves it to the person's city.
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.5, longitude: -98.35),
                                         span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 50)), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self

        // The dots: redrawn only when the pins changed (not on every tap).
        if pins.version != c.pinsVersion {
            c.pinsVersion = pins.version
            c.pins = pins
            if let r = c.renderer {
                r.pins = pins
                r.setNeedsDisplay()
            }
        }

        // The tapped pin: the one real pin view.
        let wanted = selection.flatMap { pins.byKey[$0] }
        let shown = map.annotations.compactMap { $0 as? MapPin }
        if shown.count != (wanted == nil ? 0 : 1) || shown.first?.fingerprint != wanted?.fingerprint {
            map.removeAnnotations(shown)
            if let wanted { map.addAnnotation(wanted) }
        }

        if let focus, focus.id != c.focused {
            c.focused = focus.id
            map.setVisibleMapRect(focus.rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: VenueMapKit
        var focused: UUID?
        let layer = PinLayer()
        var renderer: PinLayerRenderer?
        var pins = PinSet()
        var pinsVersion = -1

        init(_ parent: VenueMapKit) { self.parent = parent }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            if let layer = overlay as? PinLayer {
                let r = PinLayerRenderer(overlay: layer)
                r.pins = pins
                renderer = r
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MapPin else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: MapPinView.reuseID, for: annotation)
        }

        /// A tap on a dot (or within a finger's width of one) opens its card; a tap on a count
        /// bubble zooms in to its pins; a tap on empty map closes the card.
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let map = g.view as? MKMapView, map.bounds.width > 0 else { return }
            let at = g.location(in: map)
            let visible = map.visibleMapRect
            let wide = Clusters.unit(visible.width / Double(map.bounds.width)) > Clusters.citywide

            var onDot: MapPin?
            var nearest: (pin: MapPin, d: CGFloat)?
            for pin in pins.grid(wide: wide).pins(in: visible) {
                let p = map.convert(pin.coordinate, toPointTo: map)
                let d = hypot(p.x - at.x, p.y - at.y)
                if d <= 11 { onDot = pin } // later pins are drawn on top
                if d <= 24, d < (nearest?.d ?? .infinity) { nearest = (pin, d) }
            }
            parent.selection = (onDot ?? nearest?.pin)?.key
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private var lastPrefetch = Date.distantPast
        private var settleTask: Task<Void, Never>?

        /// While the map moves: load the squares about to come into view (at most every third of a second).
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            let now = Date()
            guard now.timeIntervalSince(lastPrefetch) > 0.33 else { return }
            lastPrefetch = now
            GoogleTiles.prefetch(region: mapView.region, widthPoints: mapView.bounds.width)
        }

        /// Once the map settles: Google's data credit for what's on screen.
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            let width = mapView.bounds.width
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                GoogleTiles.prefetch(region: region, widthPoints: width)
                if let text = await GoogleTiles.credit(region: region, widthPoints: width) { self.parent.credit = text }
            }
        }
    }
}

// MARK: Google tiles through the mapTiles function

/// The sign-in and App Check headers for tile requests, shared by every square for 5 minutes (both
/// tokens last much longer than that).
private actor TileAuth {
    static let shared = TileAuth()
    private var cached: (headers: [String: String], until: Date)?
    private var pending: Task<[String: String], Error>?

    func headers() async throws -> [String: String] {
        if let c = cached, c.until > Date() { return c.headers }
        if let p = pending { return try await p.value }
        let t = Task { try await GoogleTiles.freshHeaders() }
        pending = t
        defer { pending = nil }
        let h = try await t.value
        cached = (h, Date().addingTimeInterval(5 * 60))
        return h
    }
}

/// Map squares already loaded this session, kept in memory, so zooming back or panning back is
/// instant (GoogleTiles.fetch also keeps them on disk for as long as Google's Cache-Control allows).
/// A square asked for twice at once (MapKit and the prefetch) is only downloaded once.
private actor TileStore {
    static let shared = TileStore()
    private let cache: NSCache<NSURL, NSData> = {
        let c = NSCache<NSURL, NSData>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private var loading: [URL: Task<Data?, Error>] = [:]

    func data(_ url: URL) async throws -> Data? {
        if let d = cache.object(forKey: url as NSURL) { return d as Data }
        if let t = loading[url] { return try await t.value }
        let t = Task.detached { try await GoogleTiles.fetch(url) } // off this actor: it may read the disk
        loading[url] = t
        defer { loading[url] = nil }
        let d = try await t.value
        if let d { cache.setObject(d as NSData, forKey: url as NSURL, cost: d.count) }
        return d
    }
}

private enum GoogleTiles {
    /// A Hosting rewrite to the mapTiles function.
    static let base = "https://artistsphere.app/api/maptiles"
    /// Black, with streets and names, roads in hot pink, no businesses (TILE_STYLES in places.js).
    static let style = "venues"
    /// Bumped when TILE_STYLES changes, so phones drop map squares saved in the old look.
    static let version = 7

    static func tileURL(z: Int, x: Int, y: Int) -> URL {
        URL(string: "\(base)/\(z)/\(x)/\(y)?style=\(style)&v=\(version)")!
    }

    /// Map squares loaded ahead into TileStore, so they're already there when they come into view:
    /// a ring one square wide around the screen (for panning), the screen and that ring one level out
    /// (for pinching out), and the middle of the screen one level in (for pinching in). Squares
    /// already loaded aren't fetched again. Runs while the map moves (every third of a second) and when
    /// it settles.
    static func prefetch(region: MKCoordinateRegion, widthPoints: CGFloat) {
        let c = region.center, s = region.span
        guard widthPoints > 0, s.longitudeDelta > 0 else { return }
        let z0 = Int(log2(360 * Double(widthPoints) / (s.longitudeDelta * 256)).rounded())
        func column(_ lon: Double, _ n: Double) -> Int { Int(floor((lon + 180) / 360 * n)) }
        func row(_ lat: Double, _ n: Double) -> Int {
            let r = max(-85.05, min(85.05, lat)) * .pi / 180
            return Int(floor((1 - log(tan(r) + 1 / cos(r)) / .pi) / 2 * n))
        }
        var urls: [URL] = []
        // (zoom, how much of the screen's span, extra squares around it)
        for (z, part, ring) in [(z0, 1.0, 1), (z0 - 1, 1.0, 1), (z0 + 1, 0.5, 0)] where (3...20).contains(z) {
            let n = pow(2, Double(z)), count = Int(n)
            let halfLon = s.longitudeDelta * part / 2, halfLat = s.latitudeDelta * part / 2
            let x0 = column(c.longitude - halfLon, n) - ring, x1 = column(c.longitude + halfLon, n) + ring
            let y0 = max(0, row(c.latitude + halfLat, n) - ring), y1 = min(count - 1, row(c.latitude - halfLat, n) + ring)
            guard x0 <= x1, y0 <= y1, x1 - x0 <= 14, y1 - y0 <= 18 else { continue }
            for y in y0...y1 { for x in x0...x1 { urls.append(tileURL(z: z, x: ((x % count) + count) % count, y: y)) } }
        }
        // Only squares not asked for yet this session, a few at a time in the background, so the
        // prefetch never crowds out the squares MapKit is drawing right now (that made panning lag).
        let fresh = Prefetched.claim(Array(urls.prefix(90)))
        guard !fresh.isEmpty else { return }
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var next = fresh.makeIterator()
                for _ in 0..<4 {
                    guard let u = next.next() else { break }
                    group.addTask { _ = try? await TileStore.shared.data(u) }
                }
                while await group.next() != nil {
                    if let u = next.next() { group.addTask { _ = try? await TileStore.shared.data(u) } }
                }
            }
        }
    }

    /// Squares the prefetch has already asked for this session (kept to the newest few thousand).
    private enum Prefetched {
        private static let lock = NSLock()
        private static var seen: Set<URL> = []

        /// The ones not asked for yet, now marked as asked for.
        static func claim(_ urls: [URL]) -> [URL] {
            lock.lock(); defer { lock.unlock() }
            if seen.count > 4000 { seen.removeAll(keepingCapacity: true) }
            return urls.filter { seen.insert($0).inserted }
        }
    }

    /// Proof the request is from a signed-in person in the real app: a Firebase ID token and an App
    /// Check token, fetched once and reused for a few minutes rather than asked for on every square.
    static func headers() async throws -> [String: String] { try await TileAuth.shared.headers() }

    /// The Firebase SDKs keep both tokens and refresh them when they run out.
    fileprivate static func freshHeaders() async throws -> [String: String] {
        guard let user = Auth.auth().currentUser else { throw MarketError(message: "Sign in to see the map.") }
        let id = try await user.getIDToken()
        let check = try await AppCheck.appCheck().token(forcingRefresh: false).token
        return ["Authorization": "Bearer \(id)", "X-Firebase-AppCheck": check]
    }

    /// The map's own downloader, with room to keep squares on the phone between visits (the shared
    /// one keeps only 10 MB, a few screens). It keeps each square only as long as Google's
    /// Cache-Control allows, which its terms require, and talks to the server over several
    /// connections at once.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024,
                              directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                                  .appendingPathComponent("MapTiles", isDirectory: true))
        c.requestCachePolicy = .useProtocolCachePolicy
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    /// The body, or nil where Google has no map (open ocean).
    static func fetch(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        if let saved = session.configuration.urlCache?.cachedResponse(for: request),
           let r = saved.response as? HTTPURLResponse, r.statusCode == 200,
           !isStale(r) {
            return saved.data // Already on the phone: no sign-in tokens or network needed.
        }
        for (k, v) in try await headers() { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard code == 200 else { throw MarketError(message: "The map isn't loading right now.") }
        // Saved under the bare address (the sign-in headers change every hour).
        if let r = response as? HTTPURLResponse, !isStale(r) {
            session.configuration.urlCache?.storeCachedResponse(CachedURLResponse(response: r, data: data),
                                                                for: URLRequest(url: url))
        }
        return data
    }

    /// Past the max-age Google gave it (or it gave none), so it has to be fetched again.
    private static func isStale(_ r: HTTPURLResponse) -> Bool {
        let cc = (r.value(forHTTPHeaderField: "Cache-Control") ?? "").lowercased()
        guard !cc.contains("no-store"), !cc.contains("no-cache"),
              let m = cc.range(of: #"max-age=\d+"#, options: .regularExpression),
              let maxAge = Double(cc[m].dropFirst("max-age=".count)) else { return true }
        let sent = r.value(forHTTPHeaderField: "Date").flatMap { httpDate.date(from: $0) } ?? Date()
        return Date().timeIntervalSince(sent) >= maxAge
    }

    private static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// Google's data credit for an area ("Map data ©2026 Google").
    static func credit(region: MKCoordinateRegion, widthPoints: CGFloat) async -> String? {
        let span = region.span
        guard widthPoints > 0, span.longitudeDelta > 0 else { return nil }
        let zoom = max(0, min(22, Int(log2(360 * Double(widthPoints) / (span.longitudeDelta * 256)).rounded())))
        func wrap(_ lon: Double) -> Double {
            var l = lon.truncatingRemainder(dividingBy: 360)
            if l > 180 { l -= 360 } else if l < -180 { l += 360 }
            return l
        }
        let c = region.center
        var url = URLComponents(string: "\(base)/viewport")!
        url.queryItems = [
            URLQueryItem(name: "style", value: style),
            URLQueryItem(name: "zoom", value: String(zoom)),
            URLQueryItem(name: "north", value: String(min(89.9, c.latitude + span.latitudeDelta / 2))),
            URLQueryItem(name: "south", value: String(max(-89.9, c.latitude - span.latitudeDelta / 2))),
            URLQueryItem(name: "east", value: String(wrap(c.longitude + span.longitudeDelta / 2))),
            URLQueryItem(name: "west", value: String(wrap(c.longitude - span.longitudeDelta / 2))),
        ]
        guard let u = url.url, let data = try? await fetch(u),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["copyright"] as? String
    }
}

/// Google's roadmap tiles in place of Apple's map.
private final class GoogleTileOverlay: MKTileOverlay {
    /// Called on the main thread when a tile fails to load.
    var onFail: (() -> Void)?

    init() {
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        maximumZ = 20
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        GoogleTiles.tileURL(z: path.z, x: path.x, y: path.y)
    }

    // MapKit asks for 256-point tiles at the phone's screen scale; mapTiles sends 512-pixel ones, so
    // the map is sharp on every iPhone.
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let url = url(forTilePath: path)
        Task {
            do {
                result(try await TileStore.shared.data(url), nil)
            } catch {
                result(nil, error)
                await MainActor.run { self.onFail?() }
            }
        }
    }
}
