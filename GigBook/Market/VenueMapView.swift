import FirebaseAppCheck
import FirebaseAuth
import MapKit
import SwiftUI

/// Discover's venue map: every Artist Sphere venue as a little pink pin on a plain Google map, with
/// nothing else on it, just the roads in Artist Sphere's red. No businesses, labels, transit or "search this
/// area". Pinch, drag, double-tap or scroll to zoom.
///
/// The map pictures are Google roadmap tiles in the "venues" style, fetched through the mapTiles
/// Cloud Function (firebase/functions/places.js), so no Google key is in the app. MapKit only does the
/// gestures and pins: its own Apple map is hidden under the Google tiles. The app never reads the
/// phone's GPS. Android and the web draw their map from Google too (ui/VenueMap.kt, src/ui/map.tsx).
struct VenueMapView: View {
    let venues: [VenueProfile]
    /// The person's city, to start the map there.
    let city: String

    @State private var selection: String?
    @State private var focus: MapFocus?
    @State private var placed = false
    @State private var credit = ""
    @State private var message: String?

    private var pinned: [VenueProfile] { venues.filter { $0.latitude != nil && $0.longitude != nil } }

    var body: some View {
        GoogleVenueMap(venues: pinned, focus: focus, selection: $selection, credit: $credit, message: $message)
            .overlay(alignment: .top) {
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 10)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    selectedCard
                    attribution
                }
            }
            .task(id: venues.isEmpty) { await placeOnce() }
            .task(id: message) {
                guard message != nil else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                message = nil
            }
    }

    // MARK: The tapped pin, and Google's credit

    @ViewBuilder private var selectedCard: some View {
        if let s = selection, let v = pinned.first(where: { $0.id == s }) {
            NavigationLink { VenueProfileView(venue: v) } label: {
                VenueRow(venue: v)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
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
                    .foregroundStyle(Color(white: 0.24))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10).padding(.bottom, 6)
        .allowsHitTesting(false)
    }

    // MARK: Where the map starts

    /// Start where the person is: their city's venues, else the city itself, else every venue.
    private func placeOnce() async {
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
}

private extension VenueProfile {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude ?? 0, longitude: longitude ?? 0) }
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

// MARK: The map itself

private struct GoogleVenueMap: UIViewRepresentable {
    let venues: [VenueProfile]
    let focus: MapFocus?
    @Binding var selection: String?
    @Binding var credit: String
    @Binding var message: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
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
        map.register(VenuePinView.self, forAnnotationViewWithReuseIdentifier: VenuePinView.reuseID)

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

        // Pins: add new venues, drop ones that went away or moved.
        let wanted = Dictionary(venues.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let have = map.annotations.compactMap { $0 as? VenuePin }
        let stale = have.filter { pin in
            guard let v = wanted[pin.venue.id] else { return true }
            return v.latitude != pin.venue.latitude || v.longitude != pin.venue.longitude || v.name != pin.venue.name
        }
        map.removeAnnotations(stale)
        let kept = Set(have.map(\.venue.id)).subtracting(stale.map(\.venue.id))
        map.addAnnotations(venues.filter { !kept.contains($0.id) }.map(VenuePin.init))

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
        private var creditTask: Task<Void, Never>?

        init(_ parent: GoogleVenueMap) { self.parent = parent }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is VenuePin else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: VenuePinView.reuseID, for: annotation)
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let pin = view.annotation as? VenuePin { parent.selection = pin.venue.id }
        }

        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
            if mapView.selectedAnnotations.isEmpty { parent.selection = nil }
        }

        /// Google's data credit for what's on screen, once the map settles.
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            let width = mapView.bounds.width
            creditTask?.cancel()
            creditTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled, let text = await GoogleTiles.credit(region: region, widthPoints: width) else { return }
                self?.parent.credit = text
            }
        }
    }
}

// MARK: Pins

private final class VenuePin: NSObject, MKAnnotation {
    let venue: VenueProfile
    let coordinate: CLLocationCoordinate2D
    var title: String? { venue.name }

    init(_ venue: VenueProfile) {
        self.venue = venue
        coordinate = venue.coordinate
    }
}

/// A little pink pin. Every one always shows, even where they overlap.
private final class VenuePinView: MKAnnotationView {
    static let reuseID = "venue"

    private static let pin: UIImage = {
        let config = UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [.white, UIColor(Color.brand)]))
        return UIImage(systemName: "mappin.circle.fill", withConfiguration: config) ?? UIImage()
    }()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        image = Self.pin
        canShowCallout = false
        displayPriority = .required
        collisionMode = .circle
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        UIView.animate(withDuration: animated ? 0.15 : 0) {
            self.transform = selected ? CGAffineTransform(scaleX: 1.4, y: 1.4) : .identity
        }
    }
}

// MARK: Google tiles through the mapTiles function

private enum GoogleTiles {
    /// A Hosting rewrite to the mapTiles function.
    static let base = "https://artistsphere.app/api/maptiles"
    /// Roads only, in Artist Sphere's red (TILE_STYLES in places.js).
    static let style = "venues"

    static func tileURL(z: Int, x: Int, y: Int) -> URL {
        URL(string: "\(base)/\(z)/\(x)/\(y)?style=\(style)")!
    }

    /// Proof the request is from a signed-in person in the real app: a Firebase ID token and an App
    /// Check token. The Firebase SDKs keep both and refresh them when they run out.
    static func headers() async throws -> [String: String] {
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
                result(try await GoogleTiles.fetch(url), nil)
            } catch {
                result(nil, error)
                await MainActor.run { self.onFail?() }
            }
        }
    }
}
