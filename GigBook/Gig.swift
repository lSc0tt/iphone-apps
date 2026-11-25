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
    /// Stable ID for this gig's notifications.
    var uid: UUID = UUID()
    /// A `GigStatus` raw value (stored as text so new statuses never break old data).
    var statusRaw: String = GigStatus.confirmed.rawValue
    var loadIn: Date?
    /// Set length in minutes; 0 when not set. `date` is when the set starts.
    var setMinutes: Int = 0
    var contactName: String = ""
    var contactPhone: String = ""
    var contactEmail: String = ""
    /// How they pay: cash, Venmo, check...
    var paymentMethod: String = ""
    /// The marketplace booking this gig came from, or "" for gigs added by hand.
    var bookingId: String = ""

    init(date: Date = Date()) {
        self.date = date
    }

    /// A gig filled in from an accepted booking.
    convenience init(importing i: GigImport) {
        self.init(date: i.date)
        bookingId = i.bookingId
        venueName = i.venue
        venueAddress = i.address
        latitude = i.latitude
        longitude = i.longitude
        pay = i.pay
        loadIn = i.loadIn
        setMinutes = i.setMinutes
        contactName = i.contactName
        contactPhone = i.contactPhone
        contactEmail = i.contactEmail
        notes = i.notes
    }

    var status: GigStatus {
        get { GigStatus(rawValue: statusRaw) ?? .confirmed }
        set { statusRaw = newValue.rawValue }
    }

    var details: GigDetails {
        GigDetails(venue: venueName, address: venueAddress, start: date, loadIn: loadIn, setMinutes: setMinutes,
                   contactName: contactName, contactPhone: contactPhone, contactEmail: contactEmail,
                   setlist: setlist, notes: notes)
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var title: String { venueName.isEmpty ? "Untitled gig" : venueName }

    var figures: GigFigures {
        GigFigures(date: date, venue: venueName, address: venueAddress, pay: pay, expenses: expenses,
                   miles: miles, paid: paid, notes: notes, status: status)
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
