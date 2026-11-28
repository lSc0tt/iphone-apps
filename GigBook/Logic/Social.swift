import Foundation

// The social side of Giga: posts, comments, follows and reviews. Plain Foundation so the tests can
// run it on macOS; the Firebase code is in GigBook/Market/SocialBackend.swift.
//
// Firestore layout (firebase/firestore.rules enforces the same limits):
//   posts/{id}                    Post       anyone signed in reads; only the author writes it
//   posts/{id}/likes/{uid}        { uid, at } one per person; the post's likeCount moves with it
//   posts/{id}/comments/{id}      Comment    the post's commentCount moves with it
//   follows/{follower}_{target}   Follow
//   reviews/{bookingId}_{uid}     Review     only after a booked gig's date has passed

/// How someone appears on posts, comments and follows: copied in like a byline.
struct Identity: Equatable, Hashable {
    var uid: String
    var role: Role
    var name: String
    var photoURL: String = ""
    var city: String = ""
}

extension ArtistProfile {
    var identity: Identity { Identity(uid: id, role: .artist, name: name, photoURL: photoURL, city: city) }
}

extension VenueProfile {
    var identity: Identity { Identity(uid: id, role: .venue, name: name, photoURL: photoURL, city: city) }
}

enum PostKind: String, Codable, CaseIterable, Hashable {
    /// Anything: a clip, a photo, how last night went.
    case update
    /// A venue looking for an act on a date.
    case opening
    /// An artist with a free date.
    case available

    var label: String {
        switch self {
        case .update: return "Post"
        case .opening: return "Gig opening"
        case .available: return "Open date"
        }
    }

    var icon: String {
        switch self {
        case .update: return "text.bubble"
        case .opening: return "megaphone.fill"
        case .available: return "calendar.badge.checkmark"
        }
    }

    /// Venues post openings; artists post open dates. Both can post updates.
    static func allowed(for role: Role) -> [PostKind] { role == .venue ? [.update, .opening] : [.update, .available] }
}

struct Post: Codable, Equatable, Hashable, Identifiable {
    var id: String = ""
    var authorId: String = ""
    var authorRole: Role = .artist
    var authorName: String = ""
    var authorPhotoURL: String = ""
    var authorCity: String = ""
    var kind: PostKind = .update
    var text: String = ""
    /// A clip, mix or event page.
    var link: String = ""
    var photoURL: String = ""
    var genres: [String] = []
    /// The gig (openings) or the free day (open dates). Not set on updates.
    var gigDate: Date?
    /// What the venue pays (openings) or what the artist asks (open dates); 0 means "ask".
    var pay: Double = 0
    var setMinutes: Int = 0
    var likeCount: Int = 0
    var commentCount: Int = 0
    var createdAt: Date = Date()

    static let maxText = 1000

    var isDated: Bool { kind != .update }

    /// What has to be fixed before posting. `hasPhoto`: a photo is picked but not uploaded yet.
    func problems(hasPhoto: Bool = false, now: Date = Date()) -> [String] {
        var p: [String] = []
        if !PostKind.allowed(for: authorRole).contains(kind) {
            p.append(authorRole == .venue ? "Venues post gig openings, not open dates." : "Artists post open dates, not gig openings.")
        }
        if kind == .update && text.trimmed.isEmpty && link.trimmed.isEmpty && photoURL.isEmpty && !hasPhoto {
            p.append("Write something, or add a link or a photo.")
        }
        if !link.trimmed.isEmpty && Links.url(link) == nil { p.append("That link doesn't look right.") }
        if isDated {
            if let d = gigDate {
                if d <= now { p.append("Pick a date that hasn't happened yet.") }
            } else {
                p.append("Pick the date.")
            }
        }
        if pay < 0 { p.append("Pay can't be negative.") }
        return p
    }

    /// Trimmed and clipped to what the database rules allow. Counts start at zero.
    func prepared() -> Post {
        var x = self
        x.text = text.clipped(Self.maxText)
        x.link = link.trimmed.isEmpty ? "" : (Links.url(link)?.absoluteString ?? "").clipped(300)
        x.authorName = authorName.clipped(80)
        x.authorCity = authorCity.clipped(80)
        x.authorPhotoURL = authorPhotoURL.clipped(300)
        x.photoURL = photoURL.clipped(300)
        x.genres = Array(genres.prefix(8))
        if isDated {
            x.pay = max(0, min(pay, 999_999))
            x.setMinutes = max(0, min(setMinutes, 24 * 60))
        } else {
            x.gigDate = nil
            x.pay = 0
            x.setMinutes = 0
            x.genres = []
        }
        x.likeCount = 0
        x.commentCount = 0
        return x
    }

    /// Openings and open dates drop out of the feed once the date has passed.
    func isCurrent(now: Date = Date()) -> Bool { !isDated || (gigDate ?? .distantPast) > now }
}

struct Comment: Codable, Equatable, Identifiable {
    var id: String = ""
    var from: String
    var fromRole: Role
    var fromName: String
    var fromPhotoURL: String = ""
    var text: String
    var at: Date = Date()

    static let maxLength = 500
}

struct Follow: Codable, Equatable, Identifiable {
    var id: String = ""
    var follower: String
    var followerRole: Role
    var followerName: String
    var followerPhotoURL: String = ""
    var target: String
    var targetRole: Role
    var targetName: String
    var targetPhotoURL: String = ""
    var at: Date = Date()

    /// One document per pair, so following twice is impossible.
    static func docId(follower: String, target: String) -> String { "\(follower)_\(target)" }
}

/// A star rating one side of a booked gig leaves the other, after the gig.
struct Review: Codable, Equatable, Identifiable {
    var id: String = ""
    var bookingId: String
    var reviewer: String
    var reviewerRole: Role
    var reviewerName: String
    var subject: String
    var stars: Int
    var text: String = ""
    var at: Date = Date()

    static func docId(booking: String, reviewer: String) -> String { "\(booking)_\(reviewer)" }

    /// The review `me` would leave on this booking: the other side is the subject.
    static func make(for b: Booking, by me: String, stars: Int, text: String) -> Review? {
        guard me == b.venueId || me == b.artistId else { return nil }
        let venue = me == b.venueId
        return Review(id: docId(booking: b.id, reviewer: me), bookingId: b.id, reviewer: me,
                      reviewerRole: venue ? .venue : .artist, reviewerName: venue ? b.venueName : b.artistName,
                      subject: b.otherParty(of: me), stars: max(1, min(stars, 5)), text: text.clipped(1000))
    }
}

enum ReviewRules {
    /// Either side can rate the other once a booked gig's date has passed.
    static func canReview(_ b: Booking, me: String, now: Date = Date()) -> Bool {
        b.status == .accepted && b.date < now && (me == b.venueId || me == b.artistId)
    }
}

struct RatingSummary: Equatable {
    var count = 0
    var average = 0.0

    init(_ reviews: [Review]) {
        let stars = reviews.map(\.stars).filter { (1...5).contains($0) }
        count = stars.count
        average = stars.isEmpty ? 0 : Double(stars.reduce(0, +)) / Double(stars.count)
    }

    /// "4.7" or "–".
    var short: String { count == 0 ? "–" : String(format: "%.1f", average) }
}

enum FeedScope: String, CaseIterable, Hashable {
    case following, everyone, gigs

    func label(for role: Role) -> String {
        switch self {
        case .following: return "Following"
        case .everyone: return "Everyone"
        case .gigs: return role == .artist ? "Gig openings" : "Open dates"
        }
    }

    /// The gigs filter shows what the other side posts: openings to artists, open dates to venues.
    static func gigKind(for role: Role) -> PostKind { role == .artist ? .opening : .available }
}

enum Feed {
    /// Leaves out blocked people and openings or open dates that have passed.
    static func visible(_ posts: [Post], blocked: Set<String>, now: Date = Date()) -> [Post] {
        posts.filter { !blocked.contains($0.authorId) && $0.isCurrent(now: now) }
    }

    /// Firestore's `in` filter takes at most 30 values.
    static func chunks(_ ids: [String], size: Int = 30) -> [[String]] {
        stride(from: 0, to: ids.count, by: size).map { Array(ids[$0 ..< min($0 + size, ids.count)]) }
    }

    /// Joins the pages of several queries: newest first, each post once.
    static func merge(_ pages: [[Post]], limit: Int = 60) -> [Post] {
        var seen = Set<String>()
        let all = pages.joined().filter { seen.insert($0.id).inserted }
        return Array(all.sorted { $0.createdAt > $1.createdAt }.prefix(limit))
    }

    /// Gig openings and open dates: ones in my city first, then the soonest.
    static func gigsFirst(_ posts: [Post], city: String) -> [Post] {
        let key = city.searchKey
        return posts.sorted { x, y in
            let xl = !key.isEmpty && x.authorCity.searchKey.contains(key)
            let yl = !key.isEmpty && y.authorCity.searchKey.contains(key)
            if xl != yl { return xl }
            return (x.gigDate ?? .distantFuture) < (y.gigDate ?? .distantFuture)
        }
    }
}

/// Artist-side venue search, done on the published venues.
enum VenueSearch {
    static func filter(_ venues: [VenueProfile], text: String = "", city: String = "", kind: VenueKind? = nil,
                       blocked: Set<String> = []) -> [VenueProfile] {
        let words = text.searchKey.split(separator: " ").map(String.init)
        let cityKey = city.searchKey
        let hits = venues.filter { v in
            guard v.published, !blocked.contains(v.id) else { return false }
            if let kind, v.kind != kind { return false }
            let hay = ([v.name, v.about, v.city, v.address, v.kind.label] + v.genres).joined(separator: " ").searchKey
            return words.allSatisfy { hay.contains($0) }
        }
        // Venues in the artist's city first, then the most recently updated.
        return hits.sorted { x, y in
            let xl = !cityKey.isEmpty && x.city.searchKey.contains(cityKey)
            let yl = !cityKey.isEmpty && y.city.searchKey.contains(cityKey)
            if xl != yl { return xl }
            return x.updatedAt > y.updatedAt
        }
    }
}
