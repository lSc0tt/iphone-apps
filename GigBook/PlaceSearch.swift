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

/// Town and city search with Apple Maps, for an artist's or fan's location. Only the city's name is
/// ever kept (never a street address or coordinates), so nobody shares where they live.
@MainActor
final class CitySearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet {
            if query.trimmingCharacters(in: .whitespaces).count < 2 { results = [] } else { completer.queryFragment = query }
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        if #available(iOS 18.0, *) {
            completer.addressFilter = MKAddressFilter(including: .locality)
        }
    }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        // Before iOS 18 there's no city-only filter, so leave out anything that starts with a house number.
        let r = c.results.filter { !($0.title.first?.isNumber ?? true) }
        Task { @MainActor in self.results = r }
    }

    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {}

    /// The city's name ("Nashville"), the same way venues' cities are stored, so Discover matches them.
    func city(for c: MKLocalSearchCompletion) async -> String {
        let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start().mapItems.first
        if let town = item?.placemark.locality, !town.isEmpty { return town }
        return c.title.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? c.title
    }
}

/// Search for a town or city; calls `picked` with just its name.
struct CityPicker: View {
    let picked: (String) -> Void
    @StateObject private var search = CitySearch()
    @Environment(\.dismiss) private var dismiss
    @State private var resolving = false

    var body: some View {
        NavigationStack {
            List(search.results, id: \.self) { c in Group {
                Button {
                    resolving = true
                    Task {
                        picked(String((await search.city(for: c)).prefix(80)))
                        resolving = false
                        dismiss()
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(c.title).foregroundStyle(.primary)
                        if !c.subtitle.isEmpty { Text(c.subtitle).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                    }
                }
                .disabled(resolving)
                }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
            }
            .overlay {
                if search.query.isEmpty {
                    ContentUnavailableView("Find your city", systemImage: "building.2",
                                           description: Text("Just the town or city: your address is never asked for or shared."))
                }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City, e.g. Nashville")
            .navigationTitle("Your city")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// A form row showing a city; tapping it opens the city search.
struct CityRow: View {
    let label: String
    let city: String
    let picked: (String) -> Void
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            LabeledContent(label) {
                Text(city.isEmpty ? "Choose" : city).foregroundStyle(city.isEmpty ? Color.accentColor : .secondary)
            }
        }
        .foregroundStyle(.primary)
        .sheet(isPresented: $picking) { CityPicker(picked: picked) }
    }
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
            List(search.results, id: \.self) { c in Group {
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
                        if !c.subtitle.isEmpty { Text(c.subtitle).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                    }
                }
                .disabled(resolving)
                }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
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
