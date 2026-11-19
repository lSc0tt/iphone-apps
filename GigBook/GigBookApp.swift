import MapKit
import SwiftData
import SwiftUI

@main
struct GigBookApp: App {
    @StateObject private var store = ProStore(productID: "com.loganscott.gigbook.pro")

    var body: some Scene {
        WindowGroup {
            TabView {
                GigsView()
                    .tabItem { Label("Gigs", systemImage: "music.mic") }
                GigMapView()
                    .tabItem { Label("Map", systemImage: "map") }
                TotalsView()
                    .tabItem { Label("Money", systemImage: "dollarsign.circle") }
            }
            .environmentObject(store)
            .tint(.purple)
        }
        .modelContainer(for: Gig.self)
    }
}

enum Pro {
    static let appName = "Gig Book"
    static let freeGigs = 10
    static let features = [
        "Unlimited gigs (free keeps \(freeGigs))",
        "Spreadsheet export for taxes: pay, expenses, miles and the IRS mileage deduction",
        "Every gig on the map, every year's totals",
    ]
}

struct GigMapView: View {
    @Query(sort: \Gig.date, order: .reverse) private var gigs: [Gig]

    var body: some View {
        let placed = gigs.filter { $0.coordinate != nil }
        NavigationStack {
            Map {
                ForEach(placed) { g in
                    Marker(g.title, systemImage: "music.note", coordinate: g.coordinate!)
                        .tint(g.date > Date() ? .purple : .gray)
                }
            }
            .overlay(alignment: .bottom) {
                if placed.isEmpty {
                    Text("Pick a venue from Apple Maps on a gig and it shows up here.")
                        .font(.footnote)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                }
            }
            .navigationTitle("Venues")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
