import XCTest

final class DiscoverFilterTests: XCTestCase {
    private func artist(_ id: String, _ kind: ArtistKind, price: Double, genres: [String], service: String = "Set") -> ArtistProfile {
        var a = ArtistProfile(id: id, name: id, kind: kind, city: "Chicago", genres: genres)
        a.services = [Service(name: service, price: price)]
        return a.prepared(uid: id)
    }

    private func review(_ subject: String, _ stars: Int) -> Review {
        Review(bookingId: UUID().uuidString, reviewer: "r", reviewerRole: .venue, reviewerName: "R", subject: subject, stars: stars)
    }

    func testArtistFilters() {
        let list = [
            artist("dj", .dj, price: 300, genres: ["Tech house"]),
            artist("band", .band, price: 900, genres: ["Rock"], service: "Wedding reception, 3 hours"),
            artist("photo", .photographer, price: 0, genres: []),
        ]
        var f = DiscoverFilter()
        f.genre = "House"
        XCTAssertEqual(f.apply(artists: list).map(\.id), ["dj"], "House finds Tech house")

        f = DiscoverFilter()
        f.maxPrice = 500
        XCTAssertEqual(f.apply(artists: list).map(\.id), ["dj", "photo"], "Price on request still shows")

        f = DiscoverFilter()
        f.service = "wedding"
        XCTAssertEqual(f.apply(artists: list).map(\.id), ["band"])

        f = DiscoverFilter()
        f.artistKind = .photographer
        XCTAssertEqual(f.apply(artists: list).map(\.id), ["photo"])
        XCTAssertEqual(f.activeCount(artists: true), 1)

        f = DiscoverFilter()
        f.sort = .priceLow
        XCTAssertEqual(f.apply(artists: list).map(\.id), ["dj", "band", "photo"], "Ask-for-price goes last")
    }

    func testRatingFilterAndSort() {
        let list = [artist("a", .dj, price: 100, genres: ["House"]), artist("b", .dj, price: 100, genres: ["House"]),
                    artist("c", .dj, price: 100, genres: ["House"])]
        let ratings = Ratings.bySubject([review("a", 3), review("b", 5), review("b", 4)])
        var f = DiscoverFilter()
        f.minRating = 4
        XCTAssertEqual(f.apply(artists: list, ratings: ratings).map(\.id), ["b"], "Unrated and 3-star are hidden")
        f = DiscoverFilter()
        f.sort = .rating
        XCTAssertEqual(f.apply(artists: list, ratings: ratings).map(\.id), ["b", "a", "c"])
    }

    func testVenueFilters() {
        var big = VenueProfile(id: "big", name: "Big", kind: .club, city: "Chicago")
        big.capacity = 800
        big.typicalPay = "$500-1.2k + drinks"
        var small = VenueProfile(id: "small", name: "Small", kind: .bar, city: "Chicago")
        small.capacity = 60
        small.typicalPay = "Door split"
        var f = DiscoverFilter()
        f.minCapacity = 250
        XCTAssertEqual(f.apply(venues: [big, small]).map(\.id), ["big"])
        f = DiscoverFilter()
        f.minPay = 1000
        XCTAssertEqual(f.apply(venues: [big, small]).map(\.id), ["big"])
        XCTAssertEqual(DiscoverFilter.pay("$200-400 + bar tab"), 400)
        XCTAssertNil(DiscoverFilter.pay("Door split"))
    }
}
