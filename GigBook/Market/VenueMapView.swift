import FirebaseAppCheck
import FirebaseAuth
import FirebaseFunctions
import MapKit
import SwiftData
import SwiftUI

/// Discover's venue map: a black Google street map (street names, towns, parks, roads in hot pink, no
/// red) showing only the kinds of places artists play. It's always black and pink, cards and callouts
/// included, whether the phone is in light or dark mode:
/// - Artist Sphere venues and bars, clubs, music venues and event spaces on Google Maps: cyan pins
///   (acid lime where you have a booked gig; see MapPinView). The Google ones for the whole screen
///   load in one go as soon as the map settles (placesInArea), city-wide or closer.
/// Google's own business icons are hidden, so nothing else is on the map. Tap a pin for its name,
/// and a card below to open it. Pinch, drag, double-tap or scroll to zoom.
///
/// The map pictures are Google roadmap tiles in the "venues" style, through the mapTiles Cloud
/// Function, and the places come from the placesInArea function (firebase/functions/places.js), so no
/// Google key is in the app. MapKit only does the gestures and pins; its own Apple map is hidden
/// under the Google tiles. The app never reads the phone's GPS.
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
    @State private var places: [NearbyPlace] = []
    /// Areas already searched on Google, so panning back doesn't search (and pay for) them again.
    @State private var searched: [MKMapRect] = []
    @State private var searching = false
    /// Where the map settled while a search was running; looked up when that search finishes.
    @State private var waiting: MKCoordinateRegion?
    @EnvironmentObject private var bookings: BookingsModel
    @EnvironmentObject private var session: Session
    /// The gig tracker, for gigs booked outside Artist Sphere.
    @Query private var gigs: [Gig]

    /// Which venue is which Google place, worked out once each time the venues or Google places change
    /// (not on every redraw: with hundreds of each that made the map lag).
    @State private var index = MapIndex()

    /// Artist Sphere venues with a pin: claimed ones, plus unclaimed pages (made from public listings)
    /// whose Google place isn't among the places loaded. The others show as their Google pin.
    private var pinned: [VenueProfile] { index.pinned }
    /// Google places that aren't already on the map as an Artist Sphere venue.
    private var unlisted: [NearbyPlace] { index.unlisted }

    /// The Google place for an unclaimed venue page, among those loaded.
    private func googlePlace(for v: VenueProfile) -> NearbyPlace? { index.twin[v.id] }

    /// Every pin, made once each time the venues, places or booked gigs change, not on every redraw
    /// (the map redraws on every tap, search and credit change).
    @State private var pinSet = PinSet()
    /// Counts rebuilds, so only the newest one's result is kept.
    @State private var generation = 0

    private func rebuildIndex() { rebuild() }
    private func rebuildPins() { rebuild() }

    /// Matching venues to Google places and making the pins happens off the main thread: with a couple
    /// of thousand places it took long enough to make the map hitch when a new batch arrived.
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
        GoogleVenueMap(pins: pinSet, focus: focus, selection: $selection, credit: $credit, message: $message) { region in
            Task { await lookAround(region) }
        }
        .overlay(alignment: .top) {
            if let message {
                Text(message).font(.footnote).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 10)
            } else if searching {
                ProgressView()
                    .tint(Color.brand)
                    .padding(8)
                    .background(.black.opacity(0.85), in: Circle())
                    .overlay(Circle().strokeBorder(Color.brand.opacity(0.6), lineWidth: 1))
                    .padding(.top, 10)
            }
        }
        .overlay(alignment: .bottom) { attribution }
        // Tapping a pin opens its card (VenuePinCard): photos, music, hours, buttons. Half height so
        // the map stays usable above it; tapping another pin switches the card.
        .sheet(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
            placeCard
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.raised)
                .presentationCornerRadius(24)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .environment(\.colorScheme, .dark)
                .tint(Color.brand)
        }
        .navigationDestination(isPresented: Binding(get: { openVenue != nil }, set: { if !$0 { openVenue = nil } })) {
            if let v = openVenue { VenueProfileView(venue: v) }
        }
        .background(Color.black)
        // Black and pink whatever the phone's light/dark setting: the cards, their text and buttons.
        .environment(\.colorScheme, .dark)
        .tint(Color.brand)
        .task(id: venues.isEmpty) { await placeOnce() }
        .onAppear { rebuildIndex() }
        .onChange(of: venues) { rebuildIndex() }
        .onChange(of: places) { rebuildIndex() }
        .onChange(of: bookedSignature) { rebuildPins() }
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            message = nil
        }
    }

    // MARK: The tapped pin, and Google's credit

    @ViewBuilder private var placeCard: some View {
        let pin = selection.flatMap { pinSet.byKey[$0] }
        if let s = selection, s.hasPrefix("as:"), let v = pinned.first(where: { "as:\($0.id)" == s }), let p = googlePlace(for: v) {
            VenuePinCard(title: p.name, subtitle: p.type, booked: pin?.booked ?? false, googleID: p.id, venue: nil)
                .id(s)
        } else if let s = selection, s.hasPrefix("as:"), let v = pinned.first(where: { "as:\($0.id)" == s }), v.isUnclaimed {
            // An unclaimed page whose Google place isn't loaded (zoomed out): Google's card all the same,
            // found by the server from the page (and kept on it, so next time it's one step).
            VenuePinCard(title: v.name, subtitle: v.kind.label, booked: pin?.booked ?? false,
                         googleID: v.googlePlaceId, venue: nil, lookupVenueID: v.googlePlaceId == nil ? v.id : nil)
                .id(s)
        } else if let s = selection, s.hasPrefix("as:"), let v = pinned.first(where: { "as:\($0.id)" == s }) {
            VenuePinCard(title: v.name, subtitle: v.kind.label, booked: pin?.booked ?? false, googleID: nil, venue: v) { venue in
                selection = nil
                openVenue = venue
            }
            .id(s)
        } else if let s = selection, s.hasPrefix("g:"), let p = places.first(where: { "g:\($0.id)" == s }) {
            VenuePinCard(title: p.name, subtitle: p.type, booked: pin?.booked ?? false, googleID: p.id, venue: nil)
                .id(s)
        }
    }

    /// Google's logo and data credit, bottom left and never covered (Map Tiles API policies).
    private var attribution: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Image("GoogleMapsLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 16)
                .accessibilityLabel("Google Maps")
            if !credit.isEmpty {
                Text(credit)
                    .font(.system(size: 10))
                    .foregroundStyle(Color(white: 0.85))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10).padding(.bottom, 6)
        .allowsHitTesting(false)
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

    // MARK: Bars, clubs and event spaces from Google

    /// Whenever the map settles, load every bar, club, music venue and event space on screen plus a
    /// margin around it (so panning a little shows pins straight away), in one go: the server
    /// searches the area as a grid of squares at once. Areas already loaded aren't searched again
    /// (each search costs money past Google's free monthly allowance), unless you zoom in a lot
    /// further, where the closer look can show places a wide search had no room for.
    @MainActor private func lookAround(_ region: MKCoordinateRegion) async {
        // Wider than a big metro area: too many places for one look; zoom in a little first.
        guard region.span.latitudeDelta < 1.0 else { return }
        if searching { waiting = region; return }
        let visible = Self.mapRect(region)
        if searched.contains(where: { $0.contains(visible) && $0.size.width < visible.size.width * 3 }) { return }

        // The screen plus a quarter of it on each side, within what one search covers.
        let latSpan = min(1.15, region.span.latitudeDelta * 1.5)
        let lonSpan = min(1.55, region.span.longitudeDelta * 1.5)
        let area = MKCoordinateRegion(center: region.center, span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lonSpan))

        searching = true
        defer {
            searching = false
            if let next = waiting { waiting = nil; Task { await lookAround(next) } }
        }
        do {
            let found = try await NearbyPlace.search(in: area)
            searched.append(Self.mapRect(area))
            var byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for p in found { byID[p.id] = p }
            places = Array(byID.values.prefix(2000))
        } catch {
            message = error.localizedDescription
        }
    }

    private static func mapRect(_ r: MKCoordinateRegion) -> MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: min(85, r.center.latitude + r.span.latitudeDelta / 2),
                                                  longitude: r.center.longitude - r.span.longitudeDelta / 2))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: max(-85, r.center.latitude - r.span.latitudeDelta / 2),
                                                  longitude: r.center.longitude + r.span.longitudeDelta / 2))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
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

/// A bar, club, theater, live music venue or event space on Google Maps (maybe not on Artist Sphere).
struct NearbyPlace: Identifiable, Equatable {
    var id: String
    var name: String
    var address: String
    /// Google's word for it: "Live Music Venue", "Bar", "Night Club"...
    var type: String
    var latitude: Double
    var longitude: Double
    /// Opens the place in Google Maps (directions, hours, photos).
    var mapsURL: String

    /// Every one in a map area (up to about a big city across), through the placesInArea function,
    /// which searches the area as a grid of squares at once.
    static func search(in area: MKCoordinateRegion) async throws -> [NearbyPlace] {
        guard Backend.isConfigured else { throw MarketError.notConfigured }
        func wrap(_ lon: Double) -> Double {
            var l = lon.truncatingRemainder(dividingBy: 360)
            if l > 180 { l -= 360 } else if l < -180 { l += 360 }
            return l
        }
        let c = area.center, s = area.span
        let args: [String: Any] = [
            "north": min(85, c.latitude + s.latitudeDelta / 2),
            "south": max(-85, c.latitude - s.latitudeDelta / 2),
            "east": wrap(c.longitude + s.longitudeDelta / 2),
            "west": wrap(c.longitude - s.longitudeDelta / 2),
        ]
        let result: Any?
        do {
            result = try await Functions.functions(region: "us-central1").httpsCallable("placesInArea").call(args).data
        } catch let e as NSError where e.domain == FunctionsErrorDomain {
            if e.code == FunctionsErrorCode.unavailable.rawValue || e.code == FunctionsErrorCode.internal.rawValue {
                throw MarketError(message: "Couldn't load bars and clubs here. Check your connection.")
            }
            throw MarketError(message: e.localizedDescription)
        }
        let list = (result as? [String: Any])?["places"] as? [[String: Any]] ?? []
        return list.compactMap { d in
            guard let id = d["id"] as? String, !id.isEmpty,
                  let lat = (d["latitude"] as? NSNumber)?.doubleValue,
                  let lon = (d["longitude"] as? NSNumber)?.doubleValue else { return nil }
            return NearbyPlace(id: id, name: d["name"] as? String ?? "", address: d["address"] as? String ?? "",
                               type: d["type"] as? String ?? "", latitude: lat, longitude: lon,
                               mapsURL: d["mapsURL"] as? String ?? "")
        }
    }
}

/// Which Artist Sphere venue is which Google place, worked out in one pass. Places are bucketed by
/// about a kilometre, so each venue only looks at the places near it.
struct MapIndex {
    /// Claimed venues, plus unclaimed pages whose Google place isn't loaded.
    var pinned: [VenueProfile] = []
    /// Google places that aren't already on the map as an Artist Sphere venue.
    var unlisted: [NearbyPlace] = []
    /// Unclaimed venue id -> its Google place, among those loaded.
    var twin: [String: NearbyPlace] = [:]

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
        var byID: [String: Int] = [:]
        for (i, p) in places.enumerated() { byID[p.id] = i }
        var listed = Set<Int>() // places already shown as an Artist Sphere venue's pin
        for v in venues {
            guard let lat = v.latitude, let lon = v.longitude else { continue }
            let vk = Self.key(v.name)
            if v.isUnclaimed {
                // Its own Google place (kept on the page by placeDetails), else the same name (one inside
                // the other, at least 4 letters) within about 1 km, nearest first.
                if let g = v.googlePlaceId, let i = byID[g] { twin[v.id] = places[i]; continue }
                var best: (i: Int, m: Double)?
                if vk.count >= 4 {
                    for i in near(lat, lon) where keys[i].count >= 4 && (keys[i].contains(vk) || vk.contains(keys[i])) {
                        let m = meters((lat, lon), (places[i].latitude, places[i].longitude))
                        if m < 1000, m < (best?.m ?? .infinity) { best = (i, m) }
                    }
                }
                if let b = best { twin[v.id] = places[b.i]; continue }
            }
            pinned.append(v)
            // A similar name within about 160 m is the same place (Android's MapMath.withoutListed).
            for i in near(lat, lon) where !keys[i].isEmpty && !vk.isEmpty && (keys[i].contains(vk) || vk.contains(keys[i])) {
                if meters((lat, lon), (places[i].latitude, places[i].longitude)) < 160 { listed.insert(i) }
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

/// One pin: an Artist Sphere venue ("as:<id>") or a Google place ("g:<id>").
private final class MapPin: NSObject, MKAnnotation {
    let key: String
    let isArtistSphere: Bool
    /// You have an upcoming booked gig here: an acid lime pin.
    let booked: Bool
    let coordinate: CLLocationCoordinate2D
    /// Where it sits on the flat map, worked out once for drawing.
    let point: MKMapPoint
    let title: String?
    let subtitle: String?

    init(venue v: VenueProfile, booked: Bool) {
        key = "as:\(v.id)"
        isArtistSphere = true
        self.booked = booked
        coordinate = v.coordinate
        point = MKMapPoint(coordinate)
        title = v.name
        subtitle = ((booked ? ["Booked"] : []) + ["On Artist Sphere", v.kind.label]).joined(separator: " · ")
    }

    init(place p: NearbyPlace, booked: Bool) {
        key = "g:\(p.id)"
        isArtistSphere = false
        self.booked = booked
        coordinate = CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
        point = MKMapPoint(coordinate)
        title = p.name
        let line = ((booked ? ["Booked"] : []) + [p.type]).filter { !$0.isEmpty }.joined(separator: " · ")
        subtitle = line.isEmpty ? nil : line
    }

    /// Drawn bottom to top: Google places, then Artist Sphere venues, then booked ones.
    var layer: Int { booked ? 2 : (isArtistSphere ? 1 : 0) }

    /// Changes when the pin needs redrawing (moved or recoloured).
    var fingerprint: String { "\(key)|\(booked)|\(coordinate.latitude)|\(coordinate.longitude)" }
}

/// Every pin, in drawing order, with a lookup by key.
private struct PinSet {
    var version = 0
    var pins: [MapPin] = []
    var byKey: [String: MapPin] = [:]

    init() {}

    init(version: Int, pins: [MapPin]) {
        self.version = version
        self.pins = pins.enumerated().sorted { ($0.element.layer, $0.offset) < ($1.element.layer, $1.offset) }.map(\.element)
        byKey = Dictionary(pins.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }
}

/// The pins, from branding/Neon Afterhours map pins.png. Pink pins vanished on the pink roads, so
/// pins are dots in the theme's pop colours, each with a black ring that keeps them apart from the
/// roads:
/// - Every venue (Artist Sphere or Google Maps): laser cyan (#00E5FF) with a white centre.
/// - Venues you have an upcoming booked gig at: acid lime (#C6FF1A), the board's second pin type.
/// - The tapped pin: bigger, with a white ring, a black centre and a soft glow of its colour.
/// Every pin is always shown, at every zoom, even where pins overlap.
///
/// The dots are all drawn into one layer over the map (PinLayer), the way the map itself is drawn,
/// instead of one view per pin: with a thousand or more pins on screen, MapKit moving a view for
/// each one on every frame made panning and zooming stutter. Taps are matched to the nearest dot
/// (GoogleVenueMap.Coordinator.tapped), and only the tapped pin is a real view (MapPinView).
private final class PinLayer: NSObject, MKOverlay {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world

    func intersects(_ mapRect: MKMapRect) -> Bool { true }
}

private final class PinLayerRenderer: MKOverlayRenderer {
    private static let cyan = UIColor(Color.laserCyan).cgColor
    private static let lime = UIColor(Color.acidLime).cgColor
    private static let black = UIColor.black.cgColor
    private static let white = UIColor.white.cgColor

    private let lock = NSLock()
    private var stored: [MapPin] = []

    /// Set on the main thread; read by MapKit's drawing threads.
    var pins: [MapPin] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    /// Redraws only around dots that appeared, went away or changed colour (a new batch of places
    /// used to redraw the whole layer at once, a visible hitch). `margin` is in map points.
    func redraw(around points: [MKMapPoint], margin: Double) {
        guard !points.isEmpty else { return }
        if points.count > 300 || margin <= 0 { setNeedsDisplay(); return }
        for p in points {
            setNeedsDisplay(MKMapRect(x: p.x - margin, y: p.y - margin, width: 2 * margin, height: 2 * margin))
        }
    }

    /// A 20 pt dot: a 2.5 pt black ring, the colour, a white centre (sizes in screen points).
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let unit = 1 / Double(zoomScale) // one screen point, in map points
        let area = mapRect.insetBy(dx: -12 * unit, dy: -12 * unit)
        func circle(_ c: CGPoint, _ r: Double, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: c.x - r * unit, y: c.y - r * unit, width: 2 * r * unit, height: 2 * r * unit))
        }
        for pin in pins where area.contains(pin.point) {
            let c = point(for: pin.point)
            circle(c, 10, Self.black)
            circle(c, 7.5, pin.booked ? Self.lime : Self.cyan)
            circle(c, 3, Self.white)
        }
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
        isUserInteractionEnabled = false // GoogleVenueMap.Coordinator.tapped handles taps.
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

private struct GoogleVenueMap: UIViewRepresentable {
    let pins: PinSet
    let focus: MapFocus?
    @Binding var selection: String?
    @Binding var credit: String
    @Binding var message: String?
    /// The map stopped moving over this area.
    let onSettle: (MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        // Always dark (callouts, the Legal link, the grid while tiles load), whatever the phone's setting.
        map.overrideUserInterfaceStyle = .dark
        map.backgroundColor = .black
        // Nothing but Google's tiles and the pins.
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.showsScale = false
        map.showsBuildings = false
        map.showsTraffic = false
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 250, maxCenterCoordinateDistance: 12_000_000)
        // Lifts MapKit's own Legal link above Google's logo, which has to stay uncovered.
        map.layoutMargins.bottom = 28
        map.register(MapPinView.self, forAnnotationViewWithReuseIdentifier: MapPinView.reuseID)

        let tiles = GoogleTileOverlay()
        tiles.onFail = { [weak coordinator = context.coordinator] in
            coordinator?.parent.message = "The map isn't loading right now. Check your connection."
        }
        map.addOverlay(tiles, level: .aboveLabels)
        map.addOverlay(context.coordinator.layer, level: .aboveLabels) // the dots, over the tiles

        // Taps pick the nearest dot. It runs alongside MapKit's own gestures (drag, pinch, double-tap).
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

        // The dots: redrawn only when the pins changed (not on every tap, search or credit change).
        if pins.version != c.pinsVersion {
            c.pinsVersion = pins.version
            // Which dots changed: new or moved/recoloured ones, and ones that went away.
            let before = Dictionary(c.pins.map { ($0.fingerprint, $0.point) }, uniquingKeysWith: { a, _ in a })
            let now = Set(pins.pins.map(\.fingerprint))
            let changed = pins.pins.filter { before[$0.fingerprint] == nil }.map(\.point)
                + before.filter { !now.contains($0.key) }.map { $0.value }
            c.pins = pins.pins
            if let r = c.renderer {
                r.pins = pins.pins
                // 40 screen points around each dot, in map points at the current zoom.
                let perPoint = map.bounds.width > 0 ? map.visibleMapRect.width / Double(map.bounds.width) : 0
                r.redraw(around: changed, margin: 40 * perPoint)
            }
        }

        // The tapped pin: the one real pin view.
        let wanted = selection.flatMap { pins.byKey[$0] }
        let shown = map.annotations.compactMap { $0 as? MapPin }
        if shown.count != (wanted == nil ? 0 : 1) || shown.first?.fingerprint != wanted?.fingerprint {
            map.removeAnnotations(shown)
            if let wanted { map.addAnnotation(wanted) }
        }

        if let focus, focus.id != context.coordinator.focused {
            context.coordinator.focused = focus.id
            map.setVisibleMapRect(focus.rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: GoogleVenueMap
        var focused: UUID?
        let layer = PinLayer()
        var renderer: PinLayerRenderer?
        /// The pins in drawing order, for the renderer and for matching taps.
        var pins: [MapPin] = []
        var pinsVersion = -1
        private var settleTask: Task<Void, Never>?

        init(_ parent: GoogleVenueMap) { self.parent = parent }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            if let pins = overlay as? PinLayer {
                let r = PinLayerRenderer(overlay: pins)
                r.pins = self.pins
                renderer = r
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MapPin else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: MapPinView.reuseID, for: annotation)
        }

        /// A tap on a dot (or within a finger's width of one) opens its card; a tap on empty map
        /// closes it. Where dots overlap, the one drawn on top wins.
        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let map = g.view as? MKMapView else { return }
            let at = g.location(in: map)
            let visible = map.visibleMapRect
            var onDot: MapPin?
            var nearest: (pin: MapPin, d: CGFloat)?
            for pin in pins where visible.contains(pin.point) {
                let p = map.convert(pin.coordinate, toPointTo: map)
                let d = hypot(p.x - at.x, p.y - at.y)
                if d <= 11 { onDot = pin } // later pins are drawn on top
                if d <= 24, d < (nearest?.d ?? .infinity) { nearest = (pin, d) }
            }
            parent.selection = (onDot ?? nearest?.pin)?.key
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private var lastPrefetch = Date.distantPast

        /// While the map moves: load the squares about to come into view (at most every third of a second).
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            let now = Date()
            guard now.timeIntervalSince(lastPrefetch) > 0.33 else { return }
            lastPrefetch = now
            GoogleTiles.prefetch(region: mapView.region, widthPoints: mapView.bounds.width)
        }

        /// Once the map settles: Google's data credit for what's on screen, and places to look up.
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            let width = mapView.bounds.width
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self else { return }
                self.parent.onSettle(region)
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
    static let version = 4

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
        for u in urls.prefix(90) {
            Task.detached(priority: .utility) { _ = try? await TileStore.shared.data(u) }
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

/// A tapped pin's card from the map's server (mapTiles' /details), which is always running, so the
/// card never waits a few seconds for a server to start. Signed in the same way as the map squares.
enum MapServer {
    static func details(_ args: [String: String]) async throws -> [String: Any] {
        var url = URLComponents(string: "\(GoogleTiles.base)/details")!
        url.queryItems = args.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let u = url.url else { throw MarketError(message: "Couldn't load this place.") }
        var request = URLRequest(url: u, timeoutInterval: 20)
        for (k, v) in try await GoogleTiles.headers() { request.setValue(v, forHTTPHeaderField: k) }
        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw MarketError(message: "Couldn't load this place. Check your connection.")
        }
        let (data, response) = result
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketError(message: json["error"] as? String ?? "Couldn't load this place. Check your connection.")
        }
        return json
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
