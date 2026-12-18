import XCTest

/// The features from the competitor research: track record, gig agreement, show day, published fee.
final class StandOutTests: XCTestCase {
    private func review(booking: String, by reviewer: String, role: Role, stars: Int = 5) -> Review {
        Review(id: "\(booking)_\(reviewer)", bookingId: booking, reviewer: reviewer, reviewerRole: role,
               reviewerName: reviewer, subject: "A", stars: stars)
    }

    func testTrackRecordCountsGigsAndRepeatVenues() {
        let reviews = [
            review(booking: "b1", by: "flash", role: .venue),
            review(booking: "b2", by: "flash", role: .venue),
            review(booking: "b3", by: "echo", role: .venue),
            // Another artist's review of this artist never happens, and wouldn't count.
            review(booking: "b4", by: "other", role: .artist),
        ]
        let r = TrackRecord(reviews, subjectRole: .artist)
        XCTAssertEqual(r.gigs, 3)
        XCTAssertEqual(r.partners, 2)
        XCTAssertEqual(r.repeatPartners, 1)
        XCTAssertEqual(r.label(subjectRole: .artist), "3 gigs on Artist Sphere · 1 venue rebooked")
    }

    func testTrackRecordOnAVenuePageCountsArtists() {
        let reviews = [review(booking: "b1", by: "lo", role: .artist)]
        let r = TrackRecord(reviews, subjectRole: .venue)
        XCTAssertEqual(r.label(subjectRole: .venue), "1 gig on Artist Sphere")
        XCTAssertEqual(TrackRecord([], subjectRole: .artist).label(subjectRole: .artist), "")
    }

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ h: Int, _ m: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2027, month: 1, day: 8, hour: h, minute: m))!
    }

    func testShowDayWindow() {
        let start = at(21), loadIn = at(19)
        func on(_ now: Date, status: GigStatus = .confirmed) -> Bool {
            GigPlan.isShowDay(start: start, loadIn: loadIn, setMinutes: 120, status: status, now: now)
        }
        XCTAssertFalse(on(at(12)), "more than 6 hours before load-in")
        XCTAssertTrue(on(at(13)))
        XCTAssertTrue(on(at(23, 59)), "packing up after a 2-hour set")
        XCTAssertFalse(on(at(0).addingTimeInterval(86400 + 3600)), "the next morning")
        XCTAssertFalse(on(at(20), status: .hold))
    }

    func testCountdown() {
        let start = at(21), loadIn = at(19)
        XCTAssertEqual(GigPlan.countdown(start: start, loadIn: loadIn, setMinutes: 60, now: at(17, 40)), "Load-in in 1 h 20 min")
        XCTAssertEqual(GigPlan.countdown(start: start, loadIn: loadIn, setMinutes: 60, now: at(20, 15)), "Set in 45 min")
        XCTAssertEqual(GigPlan.countdown(start: start, loadIn: loadIn, setMinutes: 60, now: at(21, 30)), "On stage now")
        XCTAssertEqual(GigPlan.countdown(start: start, loadIn: loadIn, setMinutes: 60, now: at(22, 30)), "Set's over")
    }

    func testDirections() {
        XCTAssertEqual(GigPlan.directionsURL(address: "", latitude: 38.9, longitude: -77.0)?.absoluteString,
                       "https://maps.apple.com/?daddr=38.9,-77.0&dirflg=d")
        XCTAssertNotNil(GigPlan.directionsURL(address: "1 Main St", latitude: nil, longitude: nil))
        XCTAssertNil(GigPlan.directionsURL(address: "  ", latitude: nil, longitude: nil))
    }

    func testAgreementHasTheTermsAndWhatTheVenueProvides() {
        var b = Booking(venueId: "V", artistId: "A", venueName: "Flash", artistName: "DJ Lo", date: at(21), lastBy: "V")
        b.loadIn = at(20)
        b.setMinutes = 120
        b.offer = 300
        b.venuePhone = "202-555-0100"
        b.status = .accepted
        let room = GigAgreement.Room(stage: "Corner riser", soundSystem: "Funktion-One", backline: "", capacity: 200)
        let text = GigAgreement.text(b, room: room, money: { "$\(Int($0))" }, calendar: utc,
                                     locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.hasPrefix("GIG AGREEMENT\nDJ Lo at Flash"))
        XCTAssertTrue(text.contains("Load-in: 8:00 PM"))
        XCTAssertTrue(text.contains("Set: 9:00 PM-11:00 PM (2 h)"))
        XCTAssertTrue(text.contains("Pay: $300, paid by Flash through Artist Sphere. DJ Lo keeps the full amount"))
        XCTAssertTrue(text.contains("Sound: Funktion-One"))
        XCTAssertTrue(text.contains("Capacity: 200"))
        XCTAssertFalse(text.contains("Backline"), "empty fields are left out")
        XCTAssertTrue(text.contains("Venue contact: 202-555-0100"))
        XCTAssertTrue(text.contains("Status: Booked"))
    }

    func testFeeRuleMatchesTheNumbers() {
        XCTAssertEqual(PayMath.feeRule,
                       "Artists keep 100%. The venue pays a service fee on top: Artist Sphere's 2.9% (at most $75.00 a gig) "
                       + "plus payment processing, which is 0.8% (at most $5.00) from a bank account or 2.9% + 30¢ by card.")
    }
}
