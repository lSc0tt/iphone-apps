import MapKit
import SwiftUI

/// Discover's venue map: Artist Sphere venues as pink pins, and "Search this area" for music venues,
/// bars, clubs and theaters on Apple Maps (gray pins). All Apple Maps (MapKit): free, no key, and the
/// app still never reads the phone's GPS. Android and the web draw the same map from Google
/// (ui/VenueMap.kt, src/ui/map.tsx).
struct VenueMapView: View {
    let venues: [VenueProfile]
    /// The person's city, to start the map there.
    let city: String

    @State private var position: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 39.5, longitude: -98.35), span: MKCoordinateSpan(latitudeDelta: 40, longitudeDelta: 50)))
    @State private var region: MKCoordinateRegion?
    @State private var selection: String?
    @State private var places: [MKMapItem] = []
    @State private var searching = false
    @State private var moved = true
    @State private var placed = false
    @State private var message: String?

    private var pinned: [VenueProfile] { venues.filter { $0.latitude != nil && $0.longitude != nil } }

    /// Apple places that aren't already on the map as an Artist Sphere venue (same rule as MapMath.withoutListed).
    private var unlisted: [MKMapItem] {
        func key(_ s: String) -> String {
            var t = s.lowercased()
            if t.hasPrefix("the ") { t.removeFirst(4) }
            return t.filter { $0.isLetter || $0.isNumber }
        }
        return places.filter { item in
            let k = key(item.name ?? "")
            let at = CLLocation(latitude: item.placemark.coordinate.latitude, longitude: item.placemark.coordinate.longitude)
            return !pinned.contains { v in
                let vk = key(v.name)
                guard !k.isEmpty, !vk.isEmpty, k.contains(vk) || vk.contains(k) else { return false }
                return at.distance(from: CLLocation(latitude: v.latitude!, longitude: v.longitude!)) < 160
            }
        }
    }

    var body: some View {
        Map(position: $position, selection: $selection) {
            ForEach(unlisted.indices, id: \.self) { i in
                Marker(unlisted[i].name ?? "Venue", systemImage: "music.note", coordinate: unlisted[i].placemark.coordinate)
                    .tint(.gray)
                    .tag("apple:\(i)")
            }
            ForEach(pinned) { v in
                Marker(v.name, systemImage: "building.2.fill", coordinate: CLLocationCoordinate2D(latitude: v.latitude!, longitude: v.longitude!))
                    .tint(Color.brand)
                    .tag("as:\(v.id)")
            }
        }
        .mapControls { MapCompass(); MapScaleView() }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            region = ctx.region
            moved = true
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if moved {
                    Button { Task { await searchArea() } } label: {
                        Label(searching ? "Searching..." : "Search this area", systemImage: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(searching)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.top, 10)
        }
        .safeAreaInset(edge: .bottom) { selectedCard }
        .task(id: venues.isEmpty) { await placeOnce() }
    }

    // MARK: The tapped pin

    @ViewBuilder private var selectedCard: some View {
        if let s = selection, s.hasPrefix("as:"), let v = pinned.first(where: { "as:\($0.id)" == s }) {
            NavigationLink { VenueProfileView(venue: v) } label: {
                VenueRow(venue: v)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12).padding(.bottom, 8)
        } else if let s = selection, s.hasPrefix("apple:"), let i = Int(s.dropFirst(6)), unlisted.indices.contains(i) {
            let item = unlisted[i]
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name ?? "Venue").font(.headline)
                if let address = item.placemark.title { Text(address).font(.footnote).foregroundStyle(.secondary) }
                Text("On Apple Maps, not on Artist Sphere yet").font(.footnote).foregroundStyle(.secondary)
                Button { item.openInMaps() } label: { Label("Open in Maps", systemImage: "arrow.up.right.square") }
                    .buttonStyle(.bordered)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    // MARK: Where the map starts, and searching

    /// Start where the person is: their city's venues, else the city itself, else every venue.
    private func placeOnce() async {
        guard !placed else { return }
        let here = city.trimmingCharacters(in: .whitespaces).lowercased()
        let local = here.isEmpty ? [] : pinned.filter { $0.city.trimmingCharacters(in: .whitespaces).lowercased() == here }
        if !local.isEmpty {
            fit(local)
        } else if !here.isEmpty, let spot = try? await CLGeocoder().geocodeAddressString(city).first?.location?.coordinate {
            position = .region(MKCoordinateRegion(center: spot, latitudinalMeters: 16000, longitudinalMeters: 16000))
        } else if !pinned.isEmpty {
            fit(pinned)
        } else if venues.isEmpty {
            return // Still loading; try again when the venues arrive.
        }
        placed = true
    }

    private func fit(_ list: [VenueProfile]) {
        let lats = list.map { $0.latitude! }, lons = list.map { $0.longitude! }
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.05, (lats.max()! - lats.min()!) * 1.6),
                                    longitudeDelta: max(0.05, (lons.max()! - lons.min()!) * 1.6))
        position = .region(MKCoordinateRegion(center: center, span: span))
    }

    private func searchArea() async {
        guard let region else { return }
        guard region.span.latitudeDelta < 1.5 else { message = "Zoom in to a town or city first."; return }
        searching = true
        message = nil
        defer { searching = false }
        var categories: [MKPointOfInterestCategory] = [.nightlife, .theater]
        if #available(iOS 18.0, *) { categories.append(.musicVenue) }
        let request = MKLocalPointsOfInterestRequest(coordinateRegion: region)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: categories)
        do {
            places = try await MKLocalSearch(request: request).start().mapItems
            moved = false
            if places.isEmpty { message = "No music venues, bars or clubs found here." }
        } catch {
            places = []
            message = "No music venues, bars or clubs found here."
        }
    }
}
