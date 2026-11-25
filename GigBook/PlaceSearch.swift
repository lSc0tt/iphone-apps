import MapKit
import SwiftUI

/// Venue and address search with Apple Maps (free: no API key, no per-search cost).
@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet {
            if query.isEmpty { results = [] } else { completer.queryFragment = query }
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address]
    }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let r = c.results
        Task { @MainActor in self.results = r }
    }

    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {}

    func resolve(_ c: MKLocalSearchCompletion) async -> Place? {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start().mapItems.first else { return nil }
        let coord = item.placemark.coordinate
        let address = item.placemark.title ?? c.subtitle
        return Place(name: item.name ?? c.title, address: address, city: item.placemark.locality ?? "",
                     latitude: coord.latitude, longitude: coord.longitude)
    }
}

struct Place: Equatable {
    var name: String
    var address: String
    var city: String = ""
    var latitude: Double
    var longitude: Double
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Driving distance in miles between two points, by Apple Maps.
func drivingMiles(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) async throws -> Double {
    let req = MKDirections.Request()
    req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
    req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
    req.transportType = .automobile
    let r = try await MKDirections(request: req).calculate()
    guard let meters = r.routes.first?.distance else {
        throw NSError(domain: "GigBook", code: 1, userInfo: [NSLocalizedDescriptionKey: "No driving route found."])
    }
    return meters / 1609.344
}

/// A search field with Apple Maps suggestions; calls `picked` with the chosen place.
struct PlacePicker: View {
    let prompt: String
    let picked: (Place) -> Void
    @StateObject private var search = PlaceSearch()
    @Environment(\.dismiss) private var dismiss
    @State private var resolving = false

    var body: some View {
        NavigationStack {
            List(search.results, id: \.self) { c in
                Button {
                    resolving = true
                    Task {
                        if let p = await search.resolve(c) {
                            picked(p)
                            dismiss()
                        }
                        resolving = false
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(c.title).foregroundStyle(.primary)
                        if !c.subtitle.isEmpty { Text(c.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .disabled(resolving)
            }
            .overlay {
                if search.query.isEmpty {
                    ContentUnavailableView("Search Apple Maps", systemImage: "magnifyingglass", description: Text("Type a venue name or an address."))
                }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            .navigationTitle(prompt)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
