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

    private func media(_ kind: PortfolioItem.Kind, url: String = "https://x/posts/a.jpg") -> PortfolioItem {
        PortfolioItem(kind: kind, url: url, thumbURL: kind == .video ? "https://x/posts/a_thumb.jpg" : "x",
                      caption: "dropped", seconds: kind == .video ? 500 : 9)
    }

    func testMediaIsClippedAndTheFirstPictureKeptForOlderBuilds() {
        var p = post(.update, by: .artist, text: "")
        XCTAssertEqual(p.problems(hasPhoto: true, now: now), [], "photos or videos are enough")
        p.media = [media(.video)] + Array(repeating: media(.photo), count: 14) + [media(.photo, url: "")]
        let x = p.prepared()
        XCTAssertEqual(x.media?.count, Post.maxMedia)
        XCTAssertEqual(x.media?.first?.seconds, Portfolio.maxVideoSeconds)
        XCTAssertEqual(x.media?.first?.caption, "", "posts have no per-item captions")
        XCTAssertEqual(x.media?[1].thumbURL, "", "photos have no thumbnail")
        XCTAssertEqual(x.photoURL, "https://x/posts/a_thumb.jpg", "the video's still, for older builds")
        XCTAssertEqual(x.mediaItems.count, Post.maxMedia)

        var none = post(.update, by: .artist)
        none.media = []
        XCTAssertNil(none.prepared().media, "nothing saved when empty")
    }

    func testOlderPostsShowTheirOnePhoto() {
        var p = post(.update, by: .artist)
        XCTAssertEqual(p.mediaItems, [])
        p.photoURL = "https://x/old.jpg"
        XCTAssertEqual(p.mediaItems.map(\.url), ["https://x/old.jpg"])
        XCTAssertEqual(p.mediaItems.first?.kind, .photo)
    }

    func testPlace() {
        var p = post(.update, by: .venue)
        p.place = PostPlace(name: "Flash", address: "645 Florida Ave NW", city: "Washington", latitude: 38.9, longitude: -77.02)
        XCTAssertEqual(p.prepared().place?.name, "Flash")
        XCTAssertEqual(p.place?.label, "Flash · Washington")
        XCTAssertEqual(PostPlace(name: "Washington Monument", city: "Washington", latitude: 38.9, longitude: -77).label,
                       "Washington Monument", "the city isn't repeated")
        p.place = PostPlace(name: "Nowhere", latitude: 0, longitude: 0)
        XCTAssertNil(p.prepared().place, "a place with no real location is dropped")
        p.place = PostPlace(name: " ", latitude: 38.9, longitude: -77)
        XCTAssertNil(p.prepared().place)
        p.place = PostPlace(name: "Bad", latitude: 120, longitude: -77)
        XCTAssertNil(p.prepared().place)
    }

    func testTagsAreUniqueNeverTheAuthorAndMatchTheIDList() {
        var p = post(.update, by: .artist)
        p.authorId = "U"
        let a = PostTag(uid: "A", role: .artist, name: "DJ Lo")
        let v = PostTag(uid: "V", role: .venue, name: "Flash")
        p.tags = [a, v, a, PostTag(uid: "U", role: .artist, name: "Me"), PostTag(uid: "N", role: .artist, name: " ")]
        let x = p.prepared()
        XCTAssertEqual(x.tags, [a, v])
        XCTAssertEqual(x.tagged, ["A", "V"])
        XCTAssertTrue(x.isTagged("V"))
        XCTAssertFalse(x.isTagged("U"))

        p.tags = (0..<15).map { PostTag(uid: "u\($0)", role: .artist, name: "N\($0)") }
        XCTAssertEqual(p.problems(now: now), ["You can tag up to \(Post.maxTags) people."])
        XCTAssertEqual(p.prepared().tagged?.count, Post.maxTags)

        p.tags = []
        XCTAssertNil(p.prepared().tags)
        XCTAssertNil(p.prepared().tagged)
    }

    func testTagSearch() {
        let artists = [
            ArtistProfile(id: "A1", name: "DJ Lo"),
            ArtistProfile(id: "A2", name: "Lola Beats"),
            ArtistProfile(id: "me", name: "Lo Me"),
            ArtistProfile(id: "B", name: "Lo Blocked"),
            ArtistProfile(id: "H", name: "Lo Hidden", published: false),
        ]
        let venues = [VenueProfile(id: "V1", name: "Lounge Bar"), VenueProfile(id: "V2", name: "Flash")]
        let found = Tagging.candidates(artists: artists, venues: venues, text: "lo", me: "me", blocked: ["B"])
        XCTAssertEqual(found.map(\.uid), ["A2", "V1", "A1"], "names starting with it first, then A to Z")
        XCTAssertEqual(found[1].role, .venue)
        XCTAssertEqual(Tagging.candidates(artists: artists, venues: venues, text: "", me: "me", blocked: []).count, 5)

        var tags: [PostTag] = []
        XCTAssertTrue(Tagging.toggle(found[0], in: &tags))
        XCTAssertEqual(tags.map(\.uid), ["V1"])
        XCTAssertTrue(Tagging.toggle(found[0], in: &tags))
        XCTAssertEqual(tags, [])
        tags = (0..<Post.maxTags).map { PostTag(uid: "u\($0)", role: .artist, name: "N") }
        XCTAssertFalse(Tagging.toggle(found[0], in: &tags), "full")
    }

    func testProfileGridHidesBlockedAndRepeats() {
        var a = post(.update, by: .artist); a.createdAt = now.addingTimeInterval(-10)
        var b = post(.update, by: .artist); b.createdAt = now
        var blocked = post(.update, by: .artist); blocked.authorId = "B"
        var past = post(.opening, by: .venue, date: now.addingTimeInterval(-60)); past.createdAt = now.addingTimeInterval(-20)
        XCTAssertEqual(ProfileGrid.visible([a, b, a, blocked, past], blocked: ["B"]).map(\.id), [b.id, a.id, past.id],
                       "newest first, each once, nothing blocked, and past gigs stay on the profile")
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
