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

    /// Artist Sphere venues with a pin. An unclaimed page (made from public listings) whose business is
    /// among the Google places loaded shows as that Google pin instead, so tapping it opens Google's
    /// card with the photo, reviews and hours. Its address-based spot can be a few hundred metres off
    /// Google's, which also made two pins for one place.
    private var pinned: [VenueProfile] {
        venues.filter { v in
            guard v.latitude != nil, v.longitude != nil else { return false }
            return !v.isUnclaimed || googlePlace(for: v) == nil
        }
    }

    /// Google places that aren't already on the map as an Artist Sphere venue (same rule as Android's
    /// MapMath.withoutListed): a similar name within about 160 m.
    private var unlisted: [NearbyPlace] {
        let shown = pinned // claimed venues, plus unclaimed ones with no Google twin
        return places.filter { p in !shown.contains { Self.same(p, $0) } }
    }

    /// A Google place and an Artist Sphere venue are the same spot: a similar name within about 160 m.
    private static func same(_ p: NearbyPlace, _ v: VenueProfile) -> Bool {
        guard let lat = v.latitude, let lon = v.longitude else { return false }
        let k = key(p.name), vk = key(v.name)
        guard !k.isEmpty, !vk.isEmpty, k.contains(vk) || vk.contains(k) else { return false }
        return CLLocation(latitude: p.latitude, longitude: p.longitude).distance(from: CLLocation(latitude: lat, longitude: lon)) < 160
    }

    /// The Google place for an unclaimed venue page (made from public listings), so tapping its pin
    /// shows Google's card with photos, reviews and hours, as it did before the page existed.
    /// The same name (one inside the other, at least 4 letters) within about 1 km, nearest first.
    private func googlePlace(for v: VenueProfile) -> NearbyPlace? {
        guard v.isUnclaimed, let lat = v.latitude, let lon = v.longitude else { return nil }
        let vk = Self.key(v.name)
        guard vk.count >= 4 else { return places.first { Self.same($0, v) } }
        let here = CLLocation(latitude: lat, longitude: lon)
        var best: (place: NearbyPlace, meters: Double)?
        for p in places where abs(p.latitude - lat) < 0.01 && abs(p.longitude - lon) < 0.013 {
            let k = Self.key(p.name)
            guard k.count >= 4, k.contains(vk) || vk.contains(k) else { continue }
            let d = here.distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude))
            if d < 1000, d < (best?.meters ?? .infinity) { best = (p, d) }
        }
        return best?.place
    }

    /// A name boiled down for matching ("The Basement East" and "Basement East" match).
    private static func key(_ s: String) -> String {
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
    private func hasBookedGig(name: String, latitude: Double, longitude: Double, spots: [(key: String, at: CLLocation)]) -> Bool {
        let k = Self.key(name)
        let at = CLLocation(latitude: latitude, longitude: longitude)
        return spots.contains { s in
            let d = at.distance(from: s.at)
            if d < 40 { return true }
            return d < 160 && !k.isEmpty && !s.key.isEmpty && (k.contains(s.key) || s.key.contains(k))
        }
    }

    private var pins: [MapPin] {
        let ids = bookedVenueIDs
        let spots = bookedGigSpots
        return pinned.map { v in
            MapPin(venue: v, booked: ids.contains(v.id) || hasBookedGig(name: v.name, latitude: v.latitude!, longitude: v.longitude!, spots: spots))
        } + unlisted.map { p in
            MapPin(place: p, booked: hasBookedGig(name: p.name, latitude: p.latitude, longitude: p.longitude, spots: spots))
        }
    }

    var body: some View {
        GoogleVenueMap(pins: pins, focus: focus, selection: $selection, credit: $credit, message: $message) { region in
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
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            message = nil
        }
    }

    // MARK: The tapped pin, and Google's credit

    @ViewBuilder private var placeCard: some View {
        let pin = pins.first(where: { $0.key == selection })
        if let s = selection, s.hasPrefix("as:"), let v = pinned.first(where: { "as:\($0.id)" == s }), let p = googlePlace(for: v) {
            VenuePinCard(title: p.name, subtitle: p.type, booked: pin?.booked ?? false, googleID: p.id, venue: nil)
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

/// One pin: an Artist Sphere venue ("as:<id>") or a Google place ("g:<id>"). Its name shows over it
/// when tapped.
private final class MapPin: NSObject, MKAnnotation {
    let key: String
    let isArtistSphere: Bool
    /// You have an upcoming booked gig here: an acid lime pin.
    let booked: Bool
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?

    init(venue v: VenueProfile, booked: Bool) {
        key = "as:\(v.id)"
        isArtistSphere = true
        self.booked = booked
        coordinate = v.coordinate
        title = v.name
        subtitle = ((booked ? ["Booked"] : []) + ["On Artist Sphere", v.kind.label]).joined(separator: " · ")
    }

    init(place p: NearbyPlace, booked: Bool) {
        key = "g:\(p.id)"
        isArtistSphere = false
        self.booked = booked
        coordinate = CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
        title = p.name
        let line = ((booked ? ["Booked"] : []) + [p.type]).filter { !$0.isEmpty }.joined(separator: " · ")
        subtitle = line.isEmpty ? nil : line
    }

    /// Changes when the pin needs redrawing (moved or renamed).
    var fingerprint: String { "\(key)|\(booked)|\(coordinate.latitude)|\(coordinate.longitude)|\(title ?? "")|\(subtitle ?? "")" }
}

/// The pins, from branding/Neon Afterhours map pins.png. Pink pins vanished on the pink roads, so
/// pins are dots in the theme's pop colours, each with a black ring that keeps them apart from the
/// roads:
/// - Every venue (Artist Sphere or Google Maps): laser cyan (#00E5FF) with a white centre.
/// - Venues you have an upcoming booked gig at: acid lime (#C6FF1A), the board's second pin type.
/// - The tapped pin: bigger, with a white ring, a black centre and a soft glow of its colour.
/// Every pin is always shown, at every zoom, even where pins overlap (MapKit would otherwise hide
/// some as you zoom out and bring them back as you zoom in).
private final class MapPinView: MKAnnotationView {
    static let reuseID = "pin"

    private static let cyan = UIColor(Color.laserCyan)
    private static let lime = UIColor(Color.acidLime)
    private static let venueImage = dot(cyan)
    private static let bookedImage = dot(lime)
    private static let venueSelectedImage = selectedDot(cyan)
    private static let bookedSelectedImage = selectedDot(lime)

    /// A 20 pt dot: a 2.5 pt black ring, the colour, a white centre. Drawn on a 30 pt square so it's
    /// easy to tap.
    private static func dot(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { ctx in
            let c = CGPoint(x: 15, y: 15)
            circle(ctx.cgContext, c, 10, .black)
            circle(ctx.cgContext, c, 7.5, color)
            circle(ctx.cgContext, c, 3, .white)
        }
    }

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
        configure()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        configure()
    }

    private func configure() {
        let pin = annotation as? MapPin
        let booked = pin?.booked ?? false
        if isSelected {
            image = booked ? Self.bookedSelectedImage : Self.venueSelectedImage
        } else {
            image = booked ? Self.bookedImage : Self.venueImage
        }
        centerOffset = .zero // The dot's centre sits on the spot.
        displayPriority = .required
        // Booked venues on top, then Artist Sphere venues, then Google places.
        zPriority = isSelected || booked ? .max : ((pin?.isArtistSphere ?? true) ? .defaultSelected : .defaultUnselected)
    }
}

// MARK: The map itself

private struct GoogleVenueMap: UIViewRepresentable {
    let pins: [MapPin]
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

        // The whole US until placeOnce moves it to the person's city.
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.5, longitude: -98.35),
                                         span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 50)), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self

        // Pins: add new ones, drop ones that went away or changed.
        let wanted = Dictionary(pins.map { ($0.fingerprint, $0) }, uniquingKeysWith: { a, _ in a })
        let have = map.annotations.compactMap { $0 as? MapPin }
        let stale = have.filter { wanted[$0.fingerprint] == nil }
        map.removeAnnotations(stale)
        let kept = Set(have.map(\.fingerprint)).subtracting(stale.map(\.fingerprint))
        map.addAnnotations(pins.filter { !kept.contains($0.fingerprint) })

        if selection == nil {
            for a in map.selectedAnnotations { map.deselectAnnotation(a, animated: false) }
        }

        if let focus, focus.id != context.coordinator.focused {
            context.coordinator.focused = focus.id
            map.setVisibleMapRect(focus.rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: GoogleVenueMap
        var focused: UUID?
        private var settleTask: Task<Void, Never>?

        init(_ parent: GoogleVenueMap) { self.parent = parent }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MapPin else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: MapPinView.reuseID, for: annotation)
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let pin = view.annotation as? MapPin { parent.selection = pin.key }
        }

        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
            if mapView.selectedAnnotations.isEmpty { parent.selection = nil }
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

/// Map squares already loaded this session, kept in memory (never on disk, well within Google's
/// Cache-Control), so zooming back or panning back is instant. A square asked for twice at once
/// (MapKit and the prefetch) is only downloaded once.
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
        let t = Task { try await GoogleTiles.fetch(url) }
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

    /// The squares around what's on screen, one zoom level in and one out, loaded ahead into
    /// TileStore, so pinching to zoom shows the map straight away instead of waiting on each square.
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
        for z in [z0 + 1, z0 - 1, z0] where (3...20).contains(z) {
            let n = pow(2, Double(z)), count = Int(n)
            let x0 = column(c.longitude - s.longitudeDelta / 2, n), x1 = column(c.longitude + s.longitudeDelta / 2, n)
            let y0 = max(0, row(c.latitude + s.latitudeDelta / 2, n)), y1 = min(count - 1, row(c.latitude - s.latitudeDelta / 2, n))
            guard x0 <= x1, y0 <= y1, x1 - x0 <= 12, y1 - y0 <= 16 else { continue }
            for y in y0...y1 { for x in x0...x1 { urls.append(tileURL(z: z, x: ((x % count) + count) % count, y: y)) } }
        }
        for u in urls.prefix(80) {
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

    /// The body, or nil where Google has no map (open ocean). URLSession's cache keeps tiles only as
    /// long as Google's Cache-Control allows, which its terms require.
    static func fetch(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        for (k, v) in try await headers() { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard code == 200 else { throw MarketError(message: "The map isn't loading right now.") }
        return data
    }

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
