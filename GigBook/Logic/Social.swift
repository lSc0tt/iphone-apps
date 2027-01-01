import Foundation

// The social side of Artist Sphere: posts, comments, follows and reviews. Plain Foundation so the tests can
// run it on macOS; the Firebase code is in GigBook/Market/SocialBackend.swift.
//
// Firestore layout (firebase/firestore.rules enforces the same limits):
//   posts/{id}                    Post       anyone signed in reads; only the author writes it
//                                            (people tagged in it can take their own tag off)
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

extension LabelProfile {
    var identity: Identity { Identity(uid: id, role: .label, name: name, photoURL: photoURL, city: city) }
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

    /// Venues post openings; artists post open dates. Everyone can post updates (labels only those).
    static func allowed(for role: Role) -> [PostKind] {
        switch role {
        case .venue: return [.update, .opening]
        case .artist: return [.update, .available]
        case .label, .fan: return [.update]
        }
    }
}

/// Where a post happened, picked on Apple Maps (no GPS: the poster chooses the place).
struct PostPlace: Codable, Equatable, Hashable {
    var name: String = ""
    var address: String = ""
    var city: String = ""
    var latitude: Double = 0
    var longitude: Double = 0

    var isValid: Bool {
        !name.trimmed.isEmpty && latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && !(latitude == 0 && longitude == 0)
    }

    /// "Flash · Washington", for the line under the poster's name.
    var label: String {
        let c = city.trimmed
        return c.isEmpty || name.searchKey.contains(c.searchKey) ? name : "\(name) · \(c)"
    }

    func prepared() -> PostPlace? {
        guard isValid else { return nil }
        return PostPlace(name: name.clipped(120), address: address.clipped(300), city: city.clipped(80),
                         latitude: latitude, longitude: longitude)
    }
}

/// Someone tagged in a post. Their name and photo are copied in, like a byline.
struct PostTag: Codable, Equatable, Hashable, Identifiable {
    var uid: String
    var role: Role
    var name: String
    var photoURL: String = ""

    var id: String { uid }
}

extension Identity {
    var tag: PostTag { PostTag(uid: uid, role: role, name: name, photoURL: photoURL) }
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
    /// The only picture on posts made before `media`. New posts copy the first picture here too,
    /// so older builds of the app still show something.
    var photoURL: String = ""
    /// Photos and videos, in posts/{authorId}/ in Cloud Storage. Optional so older posts load.
    var media: [PortfolioItem]?
    var place: PostPlace?
    /// The people tagged, and their IDs on their own (Firestore can only search a list of plain
    /// values, for a profile's Tagged tab). Always the same people in the same order.
    var tags: [PostTag]?
    var tagged: [String]?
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
    static let maxMedia = 10
    static let maxTags = 10
    /// Where post files go in Cloud Storage: posts/{uid}/.
    static let mediaFolder = "posts"

    var isDated: Bool { kind != .update }

    /// What to show: the photos and videos, or the one photo of an older post.
    var mediaItems: [PortfolioItem] {
        if let media, !media.isEmpty { return media }
        guard !photoURL.isEmpty else { return [] }
        return [PortfolioItem(id: "\(id)_photo", kind: .photo, url: photoURL)]
    }

    var tagList: [PostTag] { tags ?? [] }

    func isTagged(_ uid: String) -> Bool { (tagged ?? []).contains(uid) }

    /// What has to be fixed before posting. `hasPhoto`: photos or videos are picked but not uploaded yet.
    func problems(hasPhoto: Bool = false, now: Date = Date()) -> [String] {
        var p: [String] = []
        if !PostKind.allowed(for: authorRole).contains(kind) {
            switch authorRole {
            case .venue: p.append("Venues post gig openings, not open dates.")
            case .artist: p.append("Artists post open dates, not gig openings.")
            case .label, .fan: p.append("Labels post updates, not gig openings or open dates.")
            }
        }
        if kind == .update && text.trimmed.isEmpty && link.trimmed.isEmpty && mediaItems.isEmpty && !hasPhoto {
            p.append("Write something, or add a link, a photo or a video.")
        }
        if tagList.count > Self.maxTags { p.append("You can tag up to \(Self.maxTags) people.") }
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
        x.media = Portfolio.prepared(media ?? [], limit: Self.maxMedia, captions: false)
        x.photoURL = photoURL.clipped(300)
        if x.photoURL.isEmpty, let first = x.media?.first?.previewURL, first.count <= 300 { x.photoURL = first }
        x.place = place?.prepared()
        // Each person once, never the author, and the ID list matching the tags.
        var seen: Set<String> = [authorId]
        let people = tagList.filter { !$0.uid.isEmpty && !$0.name.trimmed.isEmpty && seen.insert($0.uid).inserted }.prefix(Self.maxTags).map { t in
            PostTag(uid: t.uid, role: t.role, name: t.name.clipped(80), photoURL: t.photoURL.clipped(300))
        }
        x.tags = people.isEmpty ? nil : Array(people)
        x.tagged = people.isEmpty ? nil : people.map(\.uid)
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
                      reviewerRole: venue ? b.booker : .artist, reviewerName: venue ? b.venueName : b.artistName,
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

/// Proof that an artist draws, or that a venue books: gigs actually played through Artist Sphere and
/// how many of the other side came back for more. Built from public reviews, since each one is tied
/// to a real booking and bookings themselves are private to the two sides.
struct TrackRecord: Equatable {
    /// Booked gigs the other side reviewed.
    var gigs = 0
    /// Different venues (or artists, on a venue's page) behind those gigs.
    var partners = 0
    /// Partners who booked more than once.
    var repeatPartners = 0

    /// `subjectRole`: the role of the profile being shown. Only reviews from the other side count.
    init(_ reviews: [Review], subjectRole: Role) {
        var byPartner: [String: Set<String>] = [:]
        for r in reviews where r.reviewerRole != subjectRole && r.reviewerRole != .fan && !r.bookingId.isEmpty {
            byPartner[r.reviewer, default: []].insert(r.bookingId)
        }
        gigs = byPartner.values.reduce(0) { $0 + $1.count }
        partners = byPartner.count
        repeatPartners = byPartner.values.filter { $0.count > 1 }.count
    }

    /// "12 gigs · 3 venues rebooked", or "" when there's nothing to show yet.
    func label(subjectRole: Role) -> String {
        guard gigs > 0 else { return "" }
        var parts = [gigs == 1 ? "1 gig on Artist Sphere" : "\(gigs) gigs on Artist Sphere"]
        if repeatPartners > 0 {
            // On an artist's page the partners are venues (or labels); on a venue's or label's, artists.
            let who = subjectRole == .artist ? "venue" : "artist"
            parts.append(repeatPartners == 1 ? "1 \(who) rebooked" : "\(repeatPartners) \(who)s rebooked")
        }
        return parts.joined(separator: " · ")
    }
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

/// Finding people to tag in a post: published artists, venues and labels whose name matches.
enum Tagging {
    static func candidates(artists: [ArtistProfile], venues: [VenueProfile], labels: [LabelProfile] = [], text: String,
                           me: String, blocked: Set<String>, limit: Int = 50) -> [PostTag] {
        let words = text.searchKey.split(separator: " ").map(String.init)
        let people = artists.filter(\.published).map(\.identity.tag) + venues.filter(\.published).map(\.identity.tag)
            + labels.filter(\.published).map(\.identity.tag)
        var seen = Set<String>()
        let hits = people.filter { t in
            guard t.uid != me, !blocked.contains(t.uid), !t.name.trimmed.isEmpty, seen.insert(t.uid).inserted else { return false }
            let name = t.name.searchKey
            return words.allSatisfy { name.contains($0) }
        }
        // Names that start with what was typed come first, then A to Z.
        let first = words.first ?? ""
        return Array(hits.sorted { x, y in
            let xs = !first.isEmpty && x.name.searchKey.hasPrefix(first)
            let ys = !first.isEmpty && y.name.searchKey.hasPrefix(first)
            if xs != ys { return xs }
            return x.name.searchKey < y.name.searchKey
        }.prefix(limit))
    }

    /// Adds or removes someone; returns false when the post already has the most tags allowed.
    @discardableResult
    static func toggle(_ t: PostTag, in tags: inout [PostTag]) -> Bool {
        if let i = tags.firstIndex(where: { $0.uid == t.uid }) {
            tags.remove(at: i)
            return true
        }
        guard tags.count < Post.maxTags else { return false }
        tags.append(t)
        return true
    }
}

/// The tabs under a profile's header, like Instagram's grid and tagged tabs, in the order shown.
/// About (the info tab) is first, on the far left; then posts, events (tickets), services and
/// reviews. Venues have no services, so they skip that tab. Posts is still the tab a profile opens on.
/// Saved (the pages you starred) is last and only on your own profile.
enum ProfileTab: String, CaseIterable, Hashable {
    case about, posts, events, services, reviews, tagged, saved

    var icon: String {
        switch self {
        case .posts: return "square.grid.3x3"
        case .events: return "ticket"
        case .services: return "tag"
        case .reviews: return "star"
        case .tagged: return "person.crop.square"
        case .saved: return "star"
        case .about: return "info.circle"
        }
    }

    var label: String {
        switch self {
        case .posts: return "Posts"
        case .events: return "Events"
        case .services: return "Services"
        case .reviews: return "Reviews"
        case .tagged: return "Tagged"
        case .saved: return "Saved"
        case .about: return "About"
        }
    }

    /// The tabs a profile shows. Services and prices live inside the Events tab (under the
    /// tickets), so there's no separate Services tab. Saved only shows on your own profile.
    static func shown(hasServices: Bool, isMine: Bool = false) -> [ProfileTab] {
        allCases.filter { $0 != .services && ($0 != .saved || isMine) }
    }
}

enum ProfileGrid {
    /// What a profile shows in its Posts or Tagged grid: nothing by blocked people, and gig
    /// openings or open dates stay (they're part of the history), newest first.
    static func visible(_ posts: [Post], blocked: Set<String>) -> [Post] {
        var seen = Set<String>()
        return posts.filter { !blocked.contains($0.authorId) && seen.insert($0.id).inserted }
            .sorted { $0.createdAt > $1.createdAt }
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

/// Discover's label search, done on the published labels.
enum LabelSearch {
    static func filter(_ labels: [LabelProfile], text: String = "", city: String = "", genre: String? = nil,
                       demosOnly: Bool = false, blocked: Set<String> = []) -> [LabelProfile] {
        let words = text.searchKey.split(separator: " ").map(String.init)
        let cityKey = city.searchKey
        let genres = genre.map { Set(Genres.matching($0)) }
        let hits = labels.filter { l in
            guard l.published, !blocked.contains(l.id) else { return false }
            if demosOnly && !l.acceptingDemos { return false }
            if let genres, genres.isDisjoint(with: l.genres) { return false }
            let hay = ([l.name, l.about, l.city, l.kind.label] + l.genres + l.roster).joined(separator: " ").searchKey
            return words.allSatisfy { hay.contains($0) }
        }
        // Labels in my city first, then the most recently updated.
        return hits.sorted { x, y in
            let xl = !cityKey.isEmpty && x.city.searchKey.contains(cityKey)
            let yl = !cityKey.isEmpty && y.city.searchKey.contains(cityKey)
            if xl != yl { return xl }
            return x.updatedAt > y.updatedAt
        }
    }
}
