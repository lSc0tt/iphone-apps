import XCTest

/// Record label accounts: the role, the label page, demos, label bookings and Discover's label search.
final class LabelTests: XCTestCase {
    private func labelBooking() -> Booking {
        Booking(venueId: "L", artistId: "A", venueName: "Night Shift Records", artistName: "DJ Lo",
                venueAddress: "645 Florida Ave NW", venueContactName: "Sam", venuePhone: "555", venueEmail: "a@r.co",
                date: Date().addingTimeInterval(86400), offer: 400, lastBy: "L", bookerRole: .label, placeName: "Flash")
    }

    func testLabelRole() {
        XCTAssertEqual(Role.label.profileCollection, "labels")
        XCTAssertTrue(Role.label.hasProfile)
        XCTAssertTrue(Role.label.books)
        XCTAssertTrue(Role.venue.books)
        XCTAssertFalse(Role.artist.books)
        XCTAssertTrue(PayRules.canPay(.label))
        XCTAssertFalse(PayRules.getsPaid(.label))
        XCTAssertEqual(PostKind.allowed(for: .label), [.update])
    }

    func testUnknownRoleReadsAsArtist() throws {
        let r = try JSONDecoder().decode([Role].self, from: Data(#"["label","promoter"]"#.utf8))
        XCTAssertEqual(r, [.label, .artist])
    }

    func testLabelProfileProblemsAndPrepared() {
        var l = LabelProfile()
        XCTAssertEqual(l.problems.count, 3)
        l.name = "Night Shift"
        l.city = "Washington"
        l.email = "demos@nightshift.co"
        XCTAssertEqual(l.problems, [])
        l.roster = ["DJ Lo", " dj lo ", "", "Mara"]
        let p = l.prepared(uid: "L")
        XCTAssertEqual(p.id, "L")
        XCTAssertEqual(p.roster, ["DJ Lo", "Mara"])
    }

    func testDemoMessage() {
        XCTAssertEqual(Demo.problems(link: "not a link").count, 1)
        XCTAssertEqual(Demo.problems(link: "soundcloud.com/lo/demo"), [])
        let m = Demo.message(title: "Night Drive", link: "soundcloud.com/lo/demo", note: "Thanks for listening")
        XCTAssertEqual(m, "Demo: Night Drive\nhttps://soundcloud.com/lo/demo\n\nThanks for listening")
    }

    func testLabelBookingGoesInTheTrackerAtTheShowsPlace() {
        let b = labelBooking()
        XCTAssertTrue(b.byLabel)
        XCTAssertEqual(b.whereName, "Flash")
        XCTAssertEqual(GigImport(b).venue, "Flash (Night Shift Records)")
        XCTAssertEqual(GigImport(b).contactName, "Sam")
        let text = GigAgreement.text(b, room: nil, money: { "$\(Int($0))" })
        XCTAssertTrue(text.contains("DJ Lo for Night Shift Records at Flash"))
        XCTAssertTrue(text.contains("Where: Flash, 645 Florida Ave NW"))
        XCTAssertTrue(text.contains("the label covers the service fee"))
        XCTAssertTrue(text.contains("Label contact: Sam"))
        // The label is on the venue side, so it reviews as a label.
        XCTAssertEqual(Review.make(for: b, by: "L", stars: 5, text: "")?.reviewerRole, .label)
    }

    func testVenueBookingIsUnchanged() {
        var b = labelBooking()
        b.bookerRole = nil
        b.placeName = nil
        XCTAssertFalse(b.byLabel)
        XCTAssertEqual(b.whereName, "Night Shift Records")
        XCTAssertEqual(GigImport(b).venue, "Night Shift Records")
    }

    func testLabelSearch() {
        var a = LabelProfile(id: "a", name: "Night Shift", city: "Washington", genres: ["Techno"], roster: ["Mara"])
        a.acceptingDemos = false
        let b = LabelProfile(id: "b", name: "Low Tide", city: "Baltimore", genres: ["House"])
        XCTAssertEqual(LabelSearch.filter([a, b], text: "mara").map(\.id), ["a"])
        XCTAssertEqual(LabelSearch.filter([a, b], demosOnly: true).map(\.id), ["b"])
        XCTAssertEqual(LabelSearch.filter([b, a], city: "Washington").first?.id, "a")
        XCTAssertEqual(LabelSearch.filter([a, b], blocked: ["b"]).map(\.id), ["a"])
    }
}
