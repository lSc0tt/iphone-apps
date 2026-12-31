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

    func testVenuesBookOrAgreeInsteadOfAccepting() {
        let pitch = booking(.pending, lastBy: artist)
        XCTAssertEqual(BookingRules.label(.accept, for: pitch, me: venue, price: "$300"), "Book DJ Lo")
        let counter = booking(.countered, lastBy: artist)
        XCTAssertEqual(BookingRules.label(.accept, for: counter, me: venue, price: "$300"), "Agree to $300")
        // Artists still accept, and the other buttons don't change.
        XCTAssertEqual(BookingRules.label(.accept, for: booking(.pending, lastBy: venue), me: artist, price: "$300"), "Accept")
        XCTAssertEqual(BookingRules.label(.decline, for: pitch, me: venue, price: "$300"), "Decline")
    }

    func testFansAndVenuesBuyTicketsArtistsAndVenuesSellThem() {
        XCTAssertTrue(TicketRules.canBuy(.venue))
        XCTAssertTrue(TicketRules.canBuy(.fan))
        XCTAssertFalse(TicketRules.canBuy(.artist))
        XCTAssertFalse(TicketRules.canBuy(nil))
        XCTAssertTrue(TicketRules.canSell(.artist))
        XCTAssertTrue(TicketRules.canSell(.venue))
        XCTAssertFalse(TicketRules.canSell(.fan))
        XCTAssertFalse(Role.fan.hasProfile)
        XCTAssertNil(Role.fan.profileCollection)
        XCTAssertEqual(Role.artist.profileCollection, "artists")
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
        XCTAssertEqual(g.notes, "Booked through Artist Sphere: DJ set.")
    }

    func testLinks() {
        XCTAssertEqual(Links.instagram("@dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.instagram("dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.instagram("https://instagram.com/dj_lo")?.absoluteString, "https://instagram.com/dj_lo")
        XCTAssertEqual(Links.url("soundcloud.com/lo")?.absoluteString, "https://soundcloud.com/lo")
        XCTAssertNil(Links.url("not a link"))
        XCTAssertNil(Links.url(""))
    }

    // MARK: Artist types

    func testCrewDontNeedGenresButPerformersDo() {
        var a = ArtistProfile(id: "1", name: "Sam", kind: .security, city: "Chicago")
        a.services = [Service(name: "Door security, 6 hours", price: 250)]
        XCTAssertEqual(a.problems, [])
        a.kind = .dj
        XCTAssertEqual(a.problems, ["Pick at least one genre."])
        XCTAssertEqual(ArtistKind.performers.count + ArtistKind.crew.count + 1, ArtistKind.allCases.count)
    }

    func testUnknownArtistTypeReadsAsOther() throws {
        let k = try JSONDecoder().decode([ArtistKind].self, from: Data(#"["juggler","videographer"]"#.utf8))
        XCTAssertEqual(k, [.other, .videographer])
    }

    // MARK: Genres

    func testGenreGroupsFitTheSearchQuery() {
        XCTAssertEqual(Set(Genres.all).count, Genres.all.count, "No genre in two groups")
        XCTAssertTrue(Genres.families.allSatisfy { $0.genres.count <= 30 }, "Firestore's arrayContainsAny takes 30 values")
        XCTAssertTrue(Genres.matching("House").contains("Tech house"))
        XCTAssertEqual(Genres.matching("Tech house"), ["Tech house"])
        for old in ["Go-go", "Open format", "Indie", "Top 40", "Metal"] { XCTAssertTrue(Genres.all.contains(old)) }
    }

    // MARK: Portfolio

    func testOldProfilesWithoutAPortfolioStillDecode() throws {
        let json = """
        {"id":"A1","name":"Lo","kind":"dj","bio":"","city":"DC","genres":[],"services":[],"photoURL":"",
         "instagram":"","soundcloud":"","spotify":"","youtube":"","website":"","minPrice":0,"published":true,
         "updatedAt":0}
        """
        let a = try JSONDecoder().decode(ArtistProfile.self, from: Data(json.utf8))
        XCTAssertEqual(a.work, [])
    }

    func testPortfolioIsCappedAndCleaned() {
        var a = ArtistProfile()
        a.work = (0..<15).map { i in
            PortfolioItem(kind: i == 0 ? .video : .photo, url: "https://x/\(i)", thumbURL: "https://t/\(i)",
                          caption: String(repeating: "c", count: 300), seconds: 999)
        }
        a.work.append(PortfolioItem(url: ""))
        let p = a.prepared(uid: "A1")
        XCTAssertEqual(p.work.count, Portfolio.maxItems)
        XCTAssertEqual(p.work[0].seconds, Portfolio.maxVideoSeconds)
        XCTAssertEqual(p.work[0].thumbURL, "https://t/0")
        XCTAssertEqual(p.work[1].seconds, 0)
        XCTAssertEqual(p.work[1].thumbURL, "", "photos don't keep a thumbnail")
        XCTAssertEqual(p.work[1].caption.count, Portfolio.captionLength)

        var empty = ArtistProfile()
        empty.work = [PortfolioItem(url: "")]
        XCTAssertNil(empty.prepared(uid: "A1").portfolio, "an empty portfolio isn't saved at all")
    }

    func testVenuesKeepAPortfolioToo() {
        var v = VenueProfile()
        v.work = [PortfolioItem(kind: .photo, url: "https://x/1", caption: String(repeating: "c", count: 300)), PortfolioItem(url: "")]
        let p = v.prepared(uid: "V1")
        XCTAssertEqual(p.work.count, 1)
        XCTAssertEqual(p.work[0].caption.count, Portfolio.captionLength)
        XCTAssertNil(VenueProfile().prepared(uid: "V1").portfolio)
    }

    func testPortfolioIdsAndPathsMatchTheStorageRules() {
        let photo = PortfolioItem(kind: .photo)
        let video = PortfolioItem(kind: .video)
        XCTAssertTrue(photo.id.allSatisfy { $0.isLetter || $0.isNumber })
        XCTAssertNotEqual(photo.id, video.id)
        XCTAssertEqual(Portfolio.path("A1", photo), "portfolio/A1/\(photo.id).jpg")
        XCTAssertEqual(Portfolio.path("A1", video), "portfolio/A1/\(video.id).mp4")
        XCTAssertEqual(Portfolio.thumbPath("A1", video), "portfolio/A1/\(video.id)_thumb.jpg")
    }

    func testRemovedItemsAreTheOnesNoLongerKept() {
        let a = PortfolioItem(), b = PortfolioItem(), c = PortfolioItem()
        XCTAssertEqual(Portfolio.removed(from: [a, b] + [c, c], kept: [b]), [a, c])
        XCTAssertEqual(Portfolio.removed(from: [a], kept: [a]), [])
    }

    func testVideoLengthLimit() {
        XCTAssertNil(Portfolio.videoProblem(seconds: 59.9))
        XCTAssertNil(Portfolio.videoProblem(seconds: 60.4))
        XCTAssertNotNil(Portfolio.videoProblem(seconds: 75))
        XCTAssertNotNil(Portfolio.videoProblem(seconds: .nan))
        XCTAssertEqual(Portfolio.durationLabel(42), "0:42")
        XCTAssertEqual(Portfolio.durationLabel(60), "1:00")
    }

    func testPreviewIsTheStillForVideos() {
        XCTAssertEqual(PortfolioItem(kind: .video, url: "v", thumbURL: "t").previewURL, "t")
        XCTAssertEqual(PortfolioItem(kind: .photo, url: "p").previewURL, "p")
    }

    func testArtistsCanHaveSeveralRoles() {
        var a = ArtistProfile()
        a.kind = .producer
        XCTAssertEqual(a.roles, [.producer])  // saved before roles existed
        a.roles = [.producer, .dj, .producer]
        XCTAssertEqual(a.roles, [.producer, .dj])
        XCTAssertEqual(a.kind, .producer)
        XCTAssertEqual(a.rolesLabel, "Producer, DJ")
        var crew = ArtistProfile()
        crew.roles = [.photographer]
        XCTAssertFalse(crew.isPerformer)
        crew.roles = [.photographer, .dj]
        XCTAssertTrue(crew.isPerformer)
        a.published = true
        XCTAssertEqual(ArtistSearch.filter([a], kind: .dj).count, 1)
        XCTAssertEqual(ArtistSearch.filter([a], kind: .band).count, 0)
    }

    func testMusicLinksAreCleanedUp() {
        XCTAssertEqual(Music.normalizedLink(" soundcloud.com/dj/set "), "https://soundcloud.com/dj/set")
        XCTAssertEqual(Music.normalizedLink("http://youtu.be/x"), "https://youtu.be/x")
        XCTAssertNil(Music.normalizedLink("my track"))
        XCTAssertNil(Music.normalizedLink("nodot"))
        XCTAssertEqual(Music.site(of: "https://open.spotify.com/track/1"), "Spotify")
        XCTAssertEqual(Music.site(of: "https://www.example.com/a"), "example.com")
    }

    func testTrackFileTypeAndTitle() {
        let u = "https://firebasestorage.googleapis.com/v0/b/x/o/portfolio%2Fu%2Fabc.wav?alt=media&token=t"
        XCTAssertEqual(Music.fileExtension(of: u), "wav")
        XCTAssertNil(Music.fileExtension(of: "song.flac"))
        XCTAssertEqual(Track(kind: .file, url: u).sourceLabel, "WAV")
        XCTAssertEqual(Music.title(fromFileName: "late_night_mix.mp3"), "late night mix")
    }

    func testPreparedTracksDropEmptyAndClip() {
        XCTAssertNil(Music.prepared([Track(url: "")]))
        let many = (0..<12).map { Track(kind: .link, url: "https://x/\($0)", title: String(repeating: "t", count: 200), seconds: 5) }
        let p = Music.prepared(many)!
        XCTAssertEqual(p.count, Music.maxTracks)
        XCTAssertEqual(p[0].title.count, Music.titleLength)
        XCTAssertEqual(p[0].seconds, 0)
    }

    func testRemovedTracksAreOnlyUploadedFiles() {
        let file = Track(kind: .file, url: "f.mp3"), link = Track(kind: .link, url: "https://x")
        XCTAssertEqual(Music.removed(from: [file, link], kept: []), [file])
        XCTAssertEqual(Music.removed(from: [file], kept: [file]), [])
    }

    func testSearchKeyIgnoresCaseAndAccents() {
        XCTAssertEqual("  Café ".searchKey, "cafe")
    }
}
