import CoreLocation
import Foundation
import SwiftData

@Model
final class Gig {
    var date: Date = Date()
    var venueName: String = ""
    var venueAddress: String = ""
    var latitude: Double?
    var longitude: Double?
    var pay: Double = 0
    var expenses: Double = 0
    /// Miles driven for this gig (already doubled when it's a round trip).
    var miles: Double = 0
    var paid: Bool = false
    var setlist: String = ""
    var notes: String = ""
    var createdAt: Date = Date()

    init(date: Date = Date()) {
        self.date = date
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var title: String { venueName.isEmpty ? "Untitled gig" : venueName }

    var figures: GigFigures {
        GigFigures(date: date, venue: venueName, address: venueAddress, pay: pay, expenses: expenses,
                   miles: miles, paid: paid, notes: notes)
    }
}

enum Home {
    static let nameKey = "homeName"
    static let latKey = "homeLat"
    static let lonKey = "homeLon"

    static var coordinate: CLLocationCoordinate2D? {
        let d = UserDefaults.standard
        guard d.object(forKey: latKey) != nil, d.object(forKey: lonKey) != nil else { return nil }
        return CLLocationCoordinate2D(latitude: d.double(forKey: latKey), longitude: d.double(forKey: lonKey))
    }
}

func money(_ v: Double) -> String { v.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD")) }
