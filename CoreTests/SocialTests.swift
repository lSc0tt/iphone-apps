import XCTest

final class SocialTests: XCTestCase {
    private let now = Date()
    private var tomorrow: Date { now.addingTimeInterval(86400) }

    private func post(_ kind: PostKind, by role: Role, date: Date? = nil, text: String = "Hi") -> Post {
        Post(id: UUID().uuidString, authorId: "U", authorRole: role, authorName: "Lo", kind: kind, text: text, gigDate: date)
    }

    func testEachSidePostsItsOwnKindOfGig() {
        XCTAssertEqual(PostKind.allowed(for: .venue), [.update, .opening])
        XCTAssertEqual(PostKind.allowed(for: .artist), [.update, .available])
        XCTAssertEqual(post(.opening, by: .venue, date: tomorrow).problems(now: now), [])
        XCTAssertEqual(post(.available, by: .artist, date: tomorrow).problems(now: now), [])
        XCTAssertEqual(post(.opening, by: .artist, date: tomorrow).problems(now: now).count, 1)
        XCTAssertEqual(post(.available, by: .venue, date: tomorrow).problems(now: now).count, 1)
    }

    func testPostProblems() {
        XCTAssertEqual(post(.update, by: .artist, text: "  ").problems(now: now).count, 1, "an empty post")
        XCTAssertEqual(post(.update, by: .artist, text: "").problems(hasPhoto: true, now: now), [], "a photo is enough")
        var linkOnly = post(.update, by: .artist, text: "")
        linkOnly.link = "soundcloud.com/lo/mix"
        XCTAssertEqual(linkOnly.problems(now: now), [])
        linkOnly.link = "not a link"
        XCTAssertEqual(linkOnly.problems(now: now), ["That link doesn't look right."])
        XCTAssertEqual(post(.opening, by: .venue).problems(now: now), ["Pick the date."])
        XCTAssertEqual(post(.opening, by: .venue, date: now.addingTimeInterval(-60)).problems(now: now).count, 1)
    }

    func testPreparedClipsAndClearsGigFieldsOnUpdates() {
        var p = post(.update, by: .artist, date: tomorrow, text: String(repeating: "x", count: 3000))
        p.pay = 300
        p.setMinutes = 90
        p.genres = ["House"]
        p.likeCount = 99
        p.link = "youtube.com/watch?v=1"
        let x = p.prepared()
        XCTAssertEqual(x.text.count, Post.maxText)
        XCTAssertNil(x.gigDate)
        XCTAssertEqual(x.pay, 0)
        XCTAssertEqual(x.setMinutes, 0)
        XCTAssertEqual(x.genres, [])
        XCTAssertEqual(x.likeCount, 0, "counts always start at zero")
        XCTAssertEqual(x.link, "https://youtube.com/watch?v=1")

        var o = post(.opening, by: .venue, date: tomorrow)
        o.setMinutes = 5000
        o.genres = Genres.all
        let y = o.prepared()
        XCTAssertEqual(y.gigDate, tomorrow)
        XCTAssertEqual(y.setMinutes, 1440)
        XCTAssertEqual(y.genres.count, 8)
    }

    func testFeedHidesBlockedAndPastGigs() {
        var blocked = post(.update, by: .artist)
        blocked.authorId = "B"
        let past = post(.opening, by: .venue, date: now.addingTimeInterval(-60))
        let soon = post(.opening, by: .venue, date: tomorrow)
        let update = post(.update, by: .artist)
        let shown = Feed.visible([blocked, past, soon, update], blocked: ["B"], now: now).map(\.id)
        XCTAssertEqual(shown, [soon.id, update.id])
    }

    func testChunksAndMerge() {
        let ids = (0..<65).map(String.init)
        XCTAssertEqual(Feed.chunks(ids).map(\.count), [30, 30, 5])
        XCTAssertEqual(Feed.chunks([]).count, 0)

        var a = post(.update, by: .artist); a.createdAt = now
        var b = post(.update, by: .artist); b.createdAt = now.addingTimeInterval(-10)
        var c = post(.update, by: .artist); c.createdAt = now.addingTimeInterval(-5)
        XCTAssertEqual(Feed.merge([[a, b], [c, a]]).map(\.id), [a.id, c.id, b.id], "newest first, no repeats")
        XCTAssertEqual(Feed.merge([[a, b, c]], limit: 2).count, 2)
    }

    func testGigsInMyCityFirstThenSoonest() {
        var far = post(.opening, by: .venue, date: tomorrow); far.authorCity = "Baltimore"
        var localLater = post(.opening, by: .venue, date: tomorrow.addingTimeInterval(86400)); localLater.authorCity = "Washington, DC"
        var localSoon = post(.opening, by: .venue, date: tomorrow.addingTimeInterval(3600)); localSoon.authorCity = "Washington"
        XCTAssertEqual(Feed.gigsFirst([far, localLater, localSoon], city: "washington").map(\.id),
                       [localSoon.id, localLater.id, far.id])
        XCTAssertEqual(Feed.gigsFirst([localLater, far], city: "").map(\.id), [far.id, localLater.id])
    }

    func testFeedScopeShowsTheOtherSidesGigs() {
        XCTAssertEqual(FeedScope.gigKind(for: .artist), .opening)
        XCTAssertEqual(FeedScope.gigKind(for: .venue), .available)
        XCTAssertEqual(FeedScope.gigs.label(for: .artist), "Gig openings")
    }

    func testReviewsOnlyAfterABookedGig() {
        var b = Booking(id: "B1", venueId: "V", artistId: "A", venueName: "Flash", artistName: "DJ Lo",
                        date: now.addingTimeInterval(-3600), offer: 300, status: .accepted, lastBy: "V")
        XCTAssertTrue(ReviewRules.canReview(b, me: "A", now: now))
        XCTAssertTrue(ReviewRules.canReview(b, me: "V", now: now))
        XCTAssertFalse(ReviewRules.canReview(b, me: "X", now: now))
        b.status = .cancelled
        XCTAssertFalse(ReviewRules.canReview(b, me: "A", now: now))
        b.status = .accepted
        b.date = tomorrow
        XCTAssertFalse(ReviewRules.canReview(b, me: "A", now: now), "not before the gig")

        let r = Review.make(for: b, by: "A", stars: 9, text: "Great room")
        XCTAssertEqual(r?.id, "B1_A")
        XCTAssertEqual(r?.subject, "V")
        XCTAssertEqual(r?.reviewerName, "DJ Lo")
        XCTAssertEqual(r?.reviewerRole, .artist)
        XCTAssertEqual(r?.stars, 5)
        XCTAssertEqual(Review.make(for: b, by: "V", stars: 0, text: "")?.stars, 1)
        XCTAssertNil(Review.make(for: b, by: "X", stars: 4, text: ""))
    }

    func testRatingSummary() {
        XCTAssertEqual(RatingSummary([]).short, "–")
        let rs = [5, 4, 4].map { Review(bookingId: "b", reviewer: "r", reviewerRole: .venue, reviewerName: "", subject: "s", stars: $0) }
        let s = RatingSummary(rs)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.short, "4.3")
    }

    func testFollowDocIdIsOnePerPair() {
        XCTAssertEqual(Follow.docId(follower: "A", target: "V"), "A_V")
    }

    func testVenueSearch() {
        var a = VenueProfile(id: "1", name: "Flash", kind: .club, city: "Washington", genres: ["House"])
        a.updatedAt = now.addingTimeInterval(-100)
        var b = VenueProfile(id: "2", name: "The Pocket", kind: .bar, city: "Baltimore", genres: ["Jazz"])
        b.updatedAt = now
        var hidden = VenueProfile(id: "3", name: "Secret", city: "Washington")
        hidden.published = false
        let all = [a, b, hidden]
        XCTAssertEqual(VenueSearch.filter(all).map(\.id), ["2", "1"])
        XCTAssertEqual(VenueSearch.filter(all, city: "washington").map(\.id), ["1", "2"])
        XCTAssertEqual(VenueSearch.filter(all, text: "jazz").map(\.id), ["2"])
        XCTAssertEqual(VenueSearch.filter(all, kind: .club).map(\.id), ["1"])
        XCTAssertEqual(VenueSearch.filter(all, blocked: ["1"]).map(\.id), ["2"])
    }
}
