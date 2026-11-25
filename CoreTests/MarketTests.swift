import XCTest

final class MarketTests: XCTestCase {
    private let venue = "V1", artist = "A1", stranger = "X9"

    private func booking(_ status: BookingStatus, lastBy: String, date: Date = Date().addingTimeInterval(86400)) -> Booking {
        Booking(venueId: venue, artistId: artist, venueName: "Flash", artistName: "DJ Lo", date: date,
                offer: 300, status: status, lastBy: lastBy)
    }

    func testTheSideThatDidntMakeTheOfferAnswers() {
        let b = booking(.pending, lastBy: venue)
        XCTAssertEqual(BookingRules.actions(for: b, me: artist), [.accept, .counter, .decline])
        XCTAssertEqual(BookingRules.actions(for: b, me: venue), [.cancel])
        XCTAssertTrue(b.waitingOn(artist))
        XCTAssertFalse(b.waitingOn(venue))
    }

    func testCounterOfferFlipsWhoAnswers() {
        let b = booking(.countered, lastBy: artist)
        XCTAssertEqual(BookingRules.actions(for: b, me: venue), [.accept, .counter, .decline])
        XCTAssertEqual(BookingRules.actions(for: b, me: artist), [.cancel])
    }

    func testConfirmedBookingsCanBeCancelledUntilTheDate() {
        XCTAssertEqual(BookingRules.actions(for: booking(.accepted, lastBy: artist), me: venue), [.cancel])
        XCTAssertEqual(BookingRules.actions(for: booking(.accepted, lastBy: artist), me: artist), [.cancel])
        let past = booking(.accepted, lastBy: artist, date: Date().addingTimeInterval(-3600))
        XCTAssertEqual(BookingRules.actions(for: past, me: venue), [])
    }

    func testClosedBookingsAndStrangersGetNoActions() {
        XCTAssertEqual(BookingRules.actions(for: booking(.declined, lastBy: artist), me: venue), [])
        XCTAssertEqual(BookingRules.actions(for: booking(.cancelled, lastBy: venue), me: artist), [])
        XCTAssertEqual(BookingRules.actions(for: booking(.pending, lastBy: venue), me: stranger), [])
        XCTAssertFalse(booking(.pending, lastBy: venue).waitingOn(stranger))
    }

    func testStatusAfterAction() {
        XCTAssertEqual(BookingRules.status(after: .accept), .accepted)
        XCTAssertEqual(BookingRules.status(after: .counter), .countered)
        XCTAssertEqual(BookingRules.status(after: .decline), .declined)
        XCTAssertEqual(BookingRules.status(after: .cancel), .cancelled)
    }

    func testOtherParty() {
        let b = booking(.pending, lastBy: venue)
        XCTAssertEqual(b.otherParty(of: venue), artist)
        XCTAssertEqual(b.otherName(of: venue), "DJ Lo")
        XCTAssertEqual(b.otherName(of: artist), "Flash")
    }

    func testArtistProblemsAndPrepared() {
        var a = ArtistProfile()
        XCTAssertEqual(a.problems.count, 4)
        a.name = "  DJ Lo  "
        a.city = "Washington"
        a.genres = Genres.all
        a.services = [Service(name: "DJ set", minutes: 120, price: 300), Service(name: "Open to close", minutes: 2000, price: 0)]
        XCTAssertEqual(a.problems, [])
        let p = a.prepared(uid: "A1")
        XCTAssertEqual(p.id, "A1")
        XCTAssertEqual(p.name, "DJ Lo")
        XCTAssertEqual(p.genres.count, 8)
        XCTAssertEqual(p.minPrice, 300, "free/ask services don't set the starting price")
        XCTAssertEqual(p.services[1].minutes, 1440)
        a.services.append(Service(name: " ", price: -1))
        XCTAssertEqual(a.problems.count, 2)
    }

    func testVenueNeedsAWayToBeReached() {
        var v = VenueProfile(name: "Flash", address: "645 Florida Ave NW", city: "Washington")
        XCTAssertEqual(v.problems.count, 1)
        v.email = "book@flash.dc"
        XCTAssertEqual(v.problems, [])
        v.about = String(repeating: "x", count: 5000)
        XCTAssertEqual(v.prepared(uid: "V1").about.count, 2000)
    }

    func testSearch() {
        let now = Date()
        var a = ArtistProfile(id: "1", name: "Lo", kind: .dj, city: "Washington, DC", genres: ["House", "Afro house"])
        a.minPrice = 300
        a.updatedAt = now.addingTimeInterval(-100)
        var b = ArtistProfile(id: "2", name: "The Brass Section", kind: .band, city: "Baltimore", genres: ["Go-go", "Funk"])
        b.minPrice = 1200
        b.updatedAt = now
        var hidden = ArtistProfile(id: "3", name: "Hidden", city: "Washington")
        hidden.published = false
        let all = [a, b, hidden]

        XCTAssertEqual(ArtistSearch.filter(all).map(\.id), ["2", "1"], "newest first, unpublished left out")
        XCTAssertEqual(ArtistSearch.filter(all, city: "washington").map(\.id), ["1", "2"], "the venue's city first")
        XCTAssertEqual(ArtistSearch.filter(all, text: "afro HOUSE").map(\.id), ["1"])
        XCTAssertEqual(ArtistSearch.filter(all, maxPrice: 500).map(\.id), ["1"])
        XCTAssertEqual(ArtistSearch.filter(all, kind: .band).map(\.id), ["2"])
        XCTAssertEqual(ArtistSearch.filter(all, blocked: ["2"]).map(\.id), ["1"])
    }

    func testAcceptedBookingBecomesAGig() {
        var b = booking(.accepted, lastBy: artist)
        b.id = "B7"
        b.venueAddress = "645 Florida Ave NW"
        b.venuePhone = "555-0100"
        b.serviceName = "DJ set"
        b.setMinutes = 120
        let g = GigImport(b)
        XCTAssertEqual(g.bookingId, "B7")
        XCTAssertEqual(g.venue, "Flash")
        XCTAssertEqual(g.pay, 300)
        XCTAssertEqual(g.contactPhone, "555-0100")
        XCTAssertEqual(g.setMinutes, 120)
        XCTAssertEqual(g.notes, "Booked through Gig Book: DJ set.")
    }

    func testLinks() {
        XCTAssertEqual(Links.instagram("@dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.instagram("dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.instagram("https://instagram.com/dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.url("soundcloud.com/lo")?.absoluteString, "https://soundcloud.com/lo")
        XCTAssertNil(Links.url("not a link"))
        XCTAssertNil(Links.url(""))
    }

    func testSearchKeyIgnoresCaseAndAccents() {
        XCTAssertEqual("  Café ".searchKey, "cafe")
    }
}
