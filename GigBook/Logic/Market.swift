import Foundation

// The artist/venue marketplace: profiles, booking requests and the rules for them. Plain Foundation
// so the tests can run it on macOS; the Firebase code is in GigBook/Market/.
//
// Firestore layout (see firebase/firestore.rules, which enforces the same rules as BookingRules):
//   users/{uid}            { role, blocked[], createdAt }          private to the owner
//   artists/{uid}          ArtistProfile                            public once published
//   venues/{uid}           VenueProfile                             public once published
//   labels/{uid}           LabelProfile                             public once published
//   bookings/{id}          Booking                                  the venue and the artist only
//   bookings/{id}/messages Message
//   reports/{id}           Report                                   write-only; reviewed in the console

/// Each account is one of these, chosen at sign-up and never changed. Artists, venues and record
/// labels have public profiles and do business together (venues and labels book artists); fans
/// browse them and buy tickets (no public profile, so they don't post, comment or follow).
enum Role: String, Codable, CaseIterable {
    case artist, venue, label, fan

    var label: String {
        switch self {
        case .artist: return "Artist"
        case .venue: return "Venue"
        case .label: return "Label"
        case .fan: return "Fan"
        }
    }

    /// Has a public profile (artists/, venues/ or labels/{uid}) and can post, comment, follow and message.
    var hasProfile: Bool { self != .fan }

    /// Venues and labels book artists (and pay them); artists are the ones booked.
    var books: Bool { self == .venue || self == .label }

    /// Where the public profile lives, for artists, venues and labels.
    var profileCollection: String? {
        switch self {
        case .artist: return "artists"
        case .venue: return "venues"
        case .label: return "labels"
        case .fan: return nil
        }
    }

    /// A role added in a later version (on someone's post or chat) reads as an artist instead of
    /// failing the whole document.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Role(rawValue: raw) ?? .artist
    }
}

/// A group of related genres; the first one is the broad genre ("House" for Deep house, Tech house...).
struct GenreFamily: Hashable {
    let name: String
    let genres: [String]
}

/// Every genre, grouped (the list itself is GenreList.swift, made by tools/genres.py).
enum Genres {
    static let all: [String] = families.flatMap(\.genres)

    /// What a genre filter should match: a group's broad genre finds every genre in the group.
    static func matching(_ genre: String) -> [String] {
        if let f = families.first(where: { $0.genres.first == genre }) { return f.genres }
        return [genre]
    }
}

/// What an artist account does: performers, plus the crew and staff venues pay for a night.
/// Keep in step with firebase/firestore.rules, ArtistSphereWeb/src/logic/market.ts and the Android
/// Market.kt.
enum ArtistKind: String, Codable, CaseIterable {
    // Performers
    case dj, band, solo, duo, mc, producer, dancer, comedian, variety
    // Crew and staff
    case photographer, videographer, audio, lighting, visuals, stagehand
    case bartender, server, hostess, security, promoter
    case other

    var label: String {
        switch self {
        case .dj: return "DJ"
        case .band: return "Band"
        case .solo: return "Solo artist"
        case .duo: return "Duo"
        case .mc: return "MC"
        case .producer: return "Producer"
        case .dancer: return "Dancer"
        case .comedian: return "Comedian"
        case .variety: return "Variety act (magic, fire, aerial)"
        case .photographer: return "Photographer"
        case .videographer: return "Videographer / camera"
        case .audio: return "Audio engineer"
        case .lighting: return "Lighting technician"
        case .visuals: return "Visuals / VJ"
        case .stagehand: return "Stage crew / builder"
        case .bartender: return "Bartender"
        case .server: return "Server / bottle service"
        case .hostess: return "Host / hostess"
        case .security: return "Security"
        case .promoter: return "Promoter"
        case .other: return "Other"
        }
    }

    /// Performers pick genres; crew and staff don't have to.
    var isPerformer: Bool {
        switch self {
        case .dj, .band, .solo, .duo, .mc, .producer, .dancer, .comedian, .variety: return true
        default: return false
        }
    }

    // Order for pickers: performers, then crew and staff, then Other.
    static let performers = allCases.filter { $0.isPerformer }
    static let crew = allCases.filter { !$0.isPerformer && $0 != .other }

    /// Unknown values (a kind added in a later version) read as Other instead of failing the profile.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ArtistKind(rawValue: raw) ?? .other
    }
}

enum VenueKind: String, Codable, CaseIterable {
    case bar, club, restaurant, brewery, theater, eventSpace, hotel, privateEvents, other

    var label: String {
        switch self {
        case .bar: return "Bar"
        case .club: return "Club"
        case .restaurant: return "Restaurant"
        case .brewery: return "Brewery / winery"
        case .theater: return "Theater / concert hall"
        case .eventSpace: return "Event space"
        case .hotel: return "Hotel"
        case .privateEvents: return "Private events"
        case .other: return "Other"
        }
    }
}

/// What kind of record label. Keep in step with firebase/firestore.rules (validLabel),
/// ArtistSphereWeb/src/logic/market.ts and the Android Market.kt.
enum LabelKind: String, Codable, CaseIterable {
    case independent, imprint, major, collective, other

    var label: String {
        switch self {
        case .independent: return "Independent label"
        case .imprint: return "Imprint"
        case .major: return "Major label"
        case .collective: return "Collective / crew"
        case .other: return "Other"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LabelKind(rawValue: raw) ?? .other
    }
}

/// Something an artist offers, with a starting price: "DJ set, 2 h, $300".
struct Service: Codable, Equatable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String = ""
    var minutes: Int = 60
    /// Starting price in the artist's currency; 0 means "ask".
    var price: Double = 0
    var details: String = ""
}

/// A photo or short video of an artist's work, shown on their profile. The files are in Cloud
/// Storage under portfolio/{uid}/ (see `Portfolio.path`); firebase/firestore.rules only accepts
/// URLs pointing there.
struct PortfolioItem: Codable, Equatable, Hashable, Identifiable {
    enum Kind: String, Codable { case photo, video }

    var id: String = Portfolio.newId()
    var kind: Kind = .photo
    /// The photo, or the video file.
    var url: String = ""
    /// A still from the video, for the thumbnail. Empty for photos.
    var thumbURL: String = ""
    var caption: String = ""
    /// The video's length, for the badge on the thumbnail.
    var seconds: Int = 0

    /// What to show as the thumbnail.
    var previewURL: String { kind == .video && !thumbURL.isEmpty ? thumbURL : url }
}

enum Portfolio {
    static let maxItems = 12
    static let maxVideoSeconds = 60
    /// After shrinking to 720p a minute is usually 20-40 MB. storage.rules allows up to 50 MB.
    static let maxVideoBytes = 50 * 1024 * 1024
    static let captionLength = 140

    /// Letters and digits only, as storage.rules requires for file names.
    static func newId() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    /// Profile work goes in portfolio/{uid}/; photos and videos on posts in posts/{uid}/.
    static let folder = "portfolio"

    static func path(_ uid: String, _ item: PortfolioItem, in folder: String = folder) -> String {
        "\(folder)/\(uid)/\(item.id).\(item.kind == .video ? "mp4" : "jpg")"
    }

    static func thumbPath(_ uid: String, _ item: PortfolioItem, in folder: String = folder) -> String {
        "\(folder)/\(uid)/\(item.id)_thumb.jpg"
    }

    /// Items in `old` that aren't in `kept`: their files can be deleted once the profile is saved.
    static func removed(from old: [PortfolioItem], kept: [PortfolioItem]) -> [PortfolioItem] {
        let ids = Set(kept.map(\.id))
        var seen = Set<String>()
        return old.filter { !ids.contains($0.id) && seen.insert($0.id).inserted }
    }

    /// Clipped to the sizes the database rules allow; nil (not saved at all) when empty.
    /// Posts have no per-item captions (`captions: false`); the post's text is the caption.
    static func prepared(_ work: [PortfolioItem], limit: Int = maxItems, captions: Bool = true) -> [PortfolioItem]? {
        let items = work.filter { !$0.url.isEmpty }.prefix(limit).map { w in
            var w = w
            w.caption = captions ? w.caption.clipped(captionLength) : ""
            w.seconds = w.kind == .video ? max(0, min(w.seconds, maxVideoSeconds)) : 0
            if w.kind == .photo { w.thumbURL = "" }
            return w
        }
        return items.isEmpty ? nil : Array(items)
    }

    /// Why a video can't be added, or nil if it's fine.
    static func videoProblem(seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return "That video couldn't be read." }
        if seconds > Double(maxVideoSeconds) + 0.5 {
            return "Videos can be up to \(maxVideoSeconds) seconds, and that one is \(durationLabel(Int(seconds.rounded()))). Trim it in Photos (Edit) and add it again."
        }
        return nil
    }

    /// 0:42, 1:00
    static func durationLabel(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }
}

/// A track on an artist's profile ("Your music"): an MP3 or WAV they uploaded, or a link to it
/// somewhere else (SoundCloud, Spotify, YouTube, Bandcamp...). Uploaded files are in Cloud Storage
/// next to the portfolio, at portfolio/{uid}/{id}.mp3 or .wav (see `Music.path`), so deleting the
/// account's portfolio folder removes them too.
struct Track: Codable, Equatable, Hashable, Identifiable {
    enum Kind: String, Codable { case file, link }

    var id: String = Portfolio.newId()
    var kind: Kind = .file
    /// The uploaded file's download URL, or the link.
    var url: String = ""
    var title: String = ""
    /// Length of an uploaded file; 0 for links.
    var seconds: Int = 0

    /// "MP3" or "WAV" for files, or the site a link goes to ("SoundCloud").
    var sourceLabel: String {
        switch kind {
        case .file: return Music.fileExtension(of: url)?.uppercased() ?? "Audio"
        case .link: return Music.site(of: url)
        }
    }
}

enum Music {
    static let maxTracks = 10
    static let titleLength = 100
    /// A WAV at CD quality is about 10 MB a minute, so this fits a 9-10 minute WAV. storage.rules matches.
    static let maxFileBytes = 100 * 1024 * 1024
    static let maxSeconds = 2 * 60 * 60
    static let fileTypes = ["mp3", "wav"]

    static func path(_ uid: String, _ track: Track, ext: String) -> String {
        "\(Portfolio.folder)/\(uid)/\(track.id).\(ext)"
    }

    /// "mp3" or "wav" from a file name or download URL (which has the path encoded before the "?").
    static func fileExtension(of url: String) -> String? {
        let name = url.split(separator: "?").first.map(String.init) ?? url
        let ext = (name as NSString).pathExtension.lowercased()
        return fileTypes.contains(ext) ? ext : nil
    }

    /// A pasted link, cleaned up: "soundcloud.com/x" becomes "https://soundcloud.com/x". Nil if it
    /// isn't a web link.
    static func normalizedLink(_ text: String) -> String? {
        var s = text.trimmed
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if s.lowercased().hasPrefix("http://") { s = "https://" + String(s.dropFirst(7)) }
        if !s.lowercased().hasPrefix("https://") { s = "https://" + s }
        guard s.count <= 300, let u = URL(string: s), let host = u.host, host.contains(".") else { return nil }
        return s
    }

    /// The site a link goes to, for its label and icon.
    static func site(of link: String) -> String {
        let host = (URL(string: link)?.host ?? "").lowercased()
        let known: [(String, String)] = [("soundcloud", "SoundCloud"), ("spotify", "Spotify"), ("youtube", "YouTube"),
                                         ("youtu.be", "YouTube"), ("bandcamp", "Bandcamp"), ("music.apple", "Apple Music"),
                                         ("mixcloud", "Mixcloud"), ("tidal", "Tidal"), ("audiomack", "Audiomack"),
                                         ("beatport", "Beatport"), ("drive.google", "Google Drive"), ("dropbox", "Dropbox")]
        if let hit = known.first(where: { host.contains($0.0) }) { return hit.1 }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : (host.isEmpty ? "Link" : host)
    }

    /// A title from a file name: "my_track-final.wav" becomes "my track-final".
    static func title(fromFileName name: String) -> String {
        let base = (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ").trimmed
        return base.clipped(titleLength)
    }

    /// Clipped to the sizes the database rules allow; nil (not saved at all) when empty.
    static func prepared(_ tracks: [Track]) -> [Track]? {
        let items = tracks.filter { !$0.url.isEmpty }.prefix(maxTracks).map { t in
            var t = t
            t.title = t.title.clipped(titleLength)
            t.seconds = t.kind == .file ? max(0, min(t.seconds, maxSeconds)) : 0
            return t
        }
        return items.isEmpty ? nil : Array(items)
    }

    /// Uploaded tracks in `old` that aren't in `kept`: their files can be deleted once the profile is saved.
    static func removed(from old: [Track], kept: [Track]) -> [Track] {
        let ids = Set(kept.map(\.id))
        var seen = Set<String>()
        return old.filter { $0.kind == .file && !ids.contains($0.id) && seen.insert($0.id).inserted }
    }
}

struct ArtistProfile: Codable, Equatable, Identifiable {
    /// The owner's user ID (also the document ID).
    var id: String = ""
    var name: String = ""
    /// Their main role: the first of `roles`. Kept on its own so older app versions, the website and
    /// Android (which only know one role) still read it. Use `roles`.
    var kind: ArtistKind = .dj
    /// Every role they do ("Producer" and "DJ"), main one first. Optional so profiles saved with one
    /// role still load. Use `roles`.
    var kinds: [ArtistKind]?
    var bio: String = ""
    var city: String = ""
    var genres: [String] = []
    var services: [Service] = []
    var photoURL: String = ""
    /// Optional so profiles saved before portfolios existed still load. Use `work`.
    var portfolio: [PortfolioItem]?
    /// Their music: uploaded MP3s and WAVs and links. Optional so older profiles still load. Use `music`.
    var tracks: [Track]?
    var instagram: String = ""
    var soundcloud: String = ""
    var spotify: String = ""
    var youtube: String = ""
    var website: String = ""
    /// Lowest non-zero service price, kept for search. Set by `prepared()`.
    var minPrice: Double = 0
    /// Shown in venue search only when true.
    var published: Bool = true
    var updatedAt: Date = Date()

    /// Photos and videos of the artist's work, in the order they're shown.
    var work: [PortfolioItem] {
        get { portfolio ?? [] }
        set { portfolio = newValue }
    }

    static let maxRoles = 6

    /// Every role, main one first. Setting it keeps `kind` as the first.
    var roles: [ArtistKind] {
        get {
            guard let kinds, !kinds.isEmpty else { return [kind] }
            return kinds
        }
        set {
            var seen = Set<ArtistKind>()
            let list = newValue.filter { seen.insert($0).inserted }
            kinds = list.isEmpty ? nil : list
            if let first = list.first { kind = first }
        }
    }

    /// "Producer, DJ"
    var rolesLabel: String { roles.map(\.label).joined(separator: ", ") }

    /// Any performing role: performers pick genres and get an artist name.
    var isPerformer: Bool { roles.contains { $0.isPerformer } }

    /// Tracks, in the order they're shown.
    var music: [Track] {
        get { tracks ?? [] }
        set { tracks = newValue }
    }

    /// What has to be fixed before saving.
    var problems: [String] {
        var p: [String] = []
        if name.trimmed.isEmpty { p.append(isPerformer ? "Add your artist or band name." : "Add your name or business name.") }
        if city.trimmed.isEmpty { p.append("Add the city you're based in.") }
        if isPerformer && genres.isEmpty { p.append("Pick at least one genre.") }
        if services.isEmpty {
            p.append(isPerformer ? "Add at least one service, like \"DJ set, 2 hours\"."
                                      : "Add at least one service, like \"Event photos, 3 hours\".")
        }
        if services.contains(where: { $0.name.trimmed.isEmpty }) { p.append("Every service needs a name.") }
        if services.contains(where: { $0.price < 0 }) { p.append("Prices can't be negative.") }
        return p
    }

    /// Trimmed and clipped to the sizes the database rules allow, with `minPrice` filled in.
    func prepared(uid: String) -> ArtistProfile {
        var a = self
        a.id = uid
        a.name = name.clipped(80)
        a.roles = Array(roles.prefix(Self.maxRoles))
        a.bio = bio.clipped(2000)
        a.city = city.clipped(80)
        a.genres = Array(genres.prefix(8))
        a.services = services.prefix(20).map { s in
            var s = s
            s.name = s.name.clipped(80)
            s.details = s.details.clipped(500)
            s.minutes = max(0, min(s.minutes, 24 * 60))
            return s
        }
        let links: [WritableKeyPath<ArtistProfile, String>] = [\.instagram, \.soundcloud, \.spotify, \.youtube, \.website, \.photoURL]
        for k in links {
            a[keyPath: k] = a[keyPath: k].clipped(300)
        }
        a.minPrice = a.services.map(\.price).filter { $0 > 0 }.min() ?? 0
        a.portfolio = Portfolio.prepared(work)
        a.tracks = Music.prepared(music)
        return a
    }
}

struct VenueProfile: Codable, Equatable, Identifiable {
    var id: String = ""
    var name: String = ""
    var kind: VenueKind = .bar
    var about: String = ""
    var address: String = ""
    var city: String = ""
    var latitude: Double?
    var longitude: Double?
    var capacity: Int = 0
    var genres: [String] = []
    var stage: String = ""
    var soundSystem: String = ""
    var backline: String = ""
    var hours: String = ""
    /// What the venue usually pays, in their own words ("$200-400 + bar tab").
    var typicalPay: String = ""
    var photoURL: String = ""
    /// Photos and videos of the room, stage and gear. Optional so older profiles still load. Use `work`.
    var portfolio: [PortfolioItem]?
    var contactName: String = ""
    var phone: String = ""
    var email: String = ""
    var website: String = ""
    var instagram: String = ""
    var published: Bool = true
    var updatedAt: Date = Date()
    /// Set on profiles we made from public listings before the venue joined. Nobody can sign in to
    /// them until the venue claims it at artistsphere.app/claim (the claimVenue function clears this).
    /// Requests and messages to it are off until then. The app never writes it.
    var unclaimed: Bool?
    /// An unclaimed page's Google place, found once by the placeDetails function and kept on the page
    /// (with Google's spot for its pin). The app never writes it.
    var googlePlaceId: String?

    var isUnclaimed: Bool { unclaimed == true }

    var work: [PortfolioItem] {
        get { portfolio ?? [] }
        set { portfolio = newValue }
    }

    var problems: [String] {
        var p: [String] = []
        if name.trimmed.isEmpty { p.append("Add the venue's name.") }
        if address.trimmed.isEmpty { p.append("Add the address (search Apple Maps).") }
        if city.trimmed.isEmpty { p.append("Add the city.") }
        if phone.trimmed.isEmpty && email.trimmed.isEmpty { p.append("Add a phone number or email so artists can reach you.") }
        if capacity < 0 { p.append("Capacity can't be negative.") }
        return p
    }

    func prepared(uid: String) -> VenueProfile {
        var v = self
        v.id = uid
        v.unclaimed = nil
        v.googlePlaceId = nil
        let short: [WritableKeyPath<VenueProfile, String>] = [\.name, \.city, \.contactName, \.phone, \.hours, \.typicalPay]
        for k in short {
            v[keyPath: k] = v[keyPath: k].clipped(80)
        }
        let medium: [WritableKeyPath<VenueProfile, String>] = [\.address, \.email, \.website, \.instagram, \.photoURL]
        for k in medium {
            v[keyPath: k] = v[keyPath: k].clipped(300)
        }
        let long: [WritableKeyPath<VenueProfile, String>] = [\.stage, \.soundSystem, \.backline]
        for k in long {
            v[keyPath: k] = v[keyPath: k].clipped(1000)
        }
        v.about = about.clipped(2000)
        v.genres = Array(genres.prefix(8))
        v.capacity = max(0, min(capacity, 1_000_000))
        v.portfolio = Portfolio.prepared(work)
        return v
    }
}

/// A record label's page: who they are, the sound, who's on the roster and whether they take demos.
/// Labels book artists for their own shows the same way venues do (Booking.bookerRole).
struct LabelProfile: Codable, Equatable, Identifiable {
    var id: String = ""
    var name: String = ""
    var kind: LabelKind = .independent
    var about: String = ""
    var city: String = ""
    var genres: [String] = []
    /// Names of artists on the label, in the order they're shown.
    var roster: [String] = []
    /// Shows a Send a demo button to artists.
    var acceptingDemos: Bool = true
    /// What to send and how ("Private SoundCloud links, 3 tracks max").
    var demoNotes: String = ""
    var photoURL: String = ""
    /// Photos and videos: releases, artwork, label nights. Optional so it can be left out. Use `work`.
    var portfolio: [PortfolioItem]?
    var contactName: String = ""
    var phone: String = ""
    var email: String = ""
    var website: String = ""
    var instagram: String = ""
    var soundcloud: String = ""
    var spotify: String = ""
    var published: Bool = true
    var updatedAt: Date = Date()
    /// Set on label pages we made from public listings (tools/seed-labels.mjs) before the label
    /// joined. Nobody can sign in to them until the label claims it at artistsphere.app/claim;
    /// messages and demos to it are off until then. The app never writes it.
    var unclaimed: Bool?

    var isUnclaimed: Bool { unclaimed == true }

    static let maxRoster = 50
    static let demoNotesLength = 1000

    var work: [PortfolioItem] {
        get { portfolio ?? [] }
        set { portfolio = newValue }
    }

    var problems: [String] {
        var p: [String] = []
        if name.trimmed.isEmpty { p.append("Add the label's name.") }
        if city.trimmed.isEmpty { p.append("Add the city the label is based in.") }
        if phone.trimmed.isEmpty && email.trimmed.isEmpty { p.append("Add a phone number or email so artists can reach you.") }
        return p
    }

    func prepared(uid: String) -> LabelProfile {
        var l = self
        l.id = uid
        l.unclaimed = nil
        let short: [WritableKeyPath<LabelProfile, String>] = [\.name, \.city, \.contactName, \.phone]
        for k in short {
            l[keyPath: k] = l[keyPath: k].clipped(80)
        }
        let medium: [WritableKeyPath<LabelProfile, String>] = [\.email, \.website, \.instagram, \.soundcloud, \.spotify, \.photoURL]
        for k in medium {
            l[keyPath: k] = l[keyPath: k].clipped(300)
        }
        l.about = about.clipped(2000)
        l.demoNotes = demoNotes.clipped(Self.demoNotesLength)
        l.genres = Array(genres.prefix(8))
        var seen = Set<String>()
        l.roster = Array(roster.map { $0.clipped(80) }.filter { !$0.isEmpty && seen.insert($0.searchKey).inserted }.prefix(Self.maxRoster))
        l.portfolio = Portfolio.prepared(work)
        return l
    }
}

/// An artist sending a label a demo: it arrives as a direct message, so the label can reply there.
enum Demo {
    static let titleLength = 120
    static let noteLength = 1200

    static func problems(link: String) -> [String] {
        Links.url(link) == nil ? ["Add a link to the track (SoundCloud, Dropbox, Google Drive...)."] : []
    }

    /// The message the label gets.
    static func message(title: String, link: String, note: String) -> String {
        let url = Links.url(link)?.absoluteString ?? link.trimmed
        var lines = ["Demo" + (title.trimmed.isEmpty ? "" : ": \(title.clipped(titleLength))"), url]
        if !note.trimmed.isEmpty { lines += ["", note.clipped(noteLength)] }
        return String(lines.joined(separator: "\n").prefix(Message.maxLength))
    }
}

enum BookingStatus: String, Codable, CaseIterable {
    case pending, countered, accepted, declined, cancelled

    var label: String {
        switch self {
        case .pending: return "Requested"
        case .countered: return "Counter offer"
        case .accepted: return "Booked"
        case .declined: return "Declined"
        case .cancelled: return "Cancelled"
        }
    }

    /// Still being worked out: someone has to answer.
    var isOpen: Bool { self == .pending || self == .countered }
}

/// A venue (or a label) asking an artist to play. The booker's details are copied in so the artist's
/// gig tracker entry can be filled in when it's accepted, even if the booker edits its profile later.
/// A label sits on the venue side (venueId, venueName, contact) with `bookerRole` .label; the address
/// is wherever the show is and `placeName` names the room.
struct Booking: Codable, Equatable, Identifiable {
    var id: String = ""
    var venueId: String
    var artistId: String
    var venueName: String
    var artistName: String
    var venueAddress: String = ""
    var venueLatitude: Double?
    var venueLongitude: Double?
    var venueContactName: String = ""
    var venuePhone: String = ""
    var venueEmail: String = ""
    var serviceName: String = ""
    /// When the set starts.
    var date: Date
    var loadIn: Date?
    var setMinutes: Int = 0
    var offer: Double = 0
    var status: BookingStatus = .pending
    /// Who made the latest offer or change; the other side is the one who answers.
    var lastBy: String
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    /// Set to .label when a label books; missing (a venue) on everything else.
    var bookerRole: Role?
    /// Where a label's show is ("Flash"), when the booker isn't the venue itself.
    var placeName: String?

    /// Who's on the venue side: a venue or a label.
    var booker: Role { bookerRole == .label ? .label : .venue }
    var byLabel: Bool { booker == .label }
    /// The room's name: the venue, or where the label's show is.
    var whereName: String {
        if let p = placeName?.trimmed, !p.isEmpty { return p }
        return byLabel ? "" : venueName
    }

    func otherParty(of me: String) -> String { me == venueId ? artistId : venueId }
    func otherName(of me: String) -> String { me == venueId ? artistName : venueName }

    /// Needs my answer.
    func waitingOn(_ me: String) -> Bool { status.isOpen && lastBy != me && (me == venueId || me == artistId) }
}

struct Message: Codable, Equatable, Identifiable {
    var id: String = ""
    var from: String
    var text: String
    var at: Date = Date()

    static let maxLength = 2000
}

enum BookingAction: String, CaseIterable {
    case accept, counter, decline, cancel

    var label: String {
        switch self {
        case .accept: return "Accept"
        case .counter: return "Counter offer"
        case .decline: return "Decline"
        case .cancel: return "Cancel booking"
        }
    }
}

/// Who can do what to a booking. firebase/firestore.rules checks the same thing on the server.
enum BookingRules {
    static func actions(for b: Booking, me: String, now: Date = Date()) -> [BookingAction] {
        guard me == b.venueId || me == b.artistId else { return [] }
        switch b.status {
        case .pending, .countered:
            // The side that made the last offer can only withdraw it; the other side answers.
            return b.lastBy == me ? [.cancel] : [.accept, .counter, .decline]
        case .accepted:
            return b.date > now ? [.cancel] : []
        case .declined, .cancelled:
            return []
        }
    }

    /// The button for `a`, worded for who's pressing it. Artists accept gigs; a venue doesn't
    /// "accept" anything, it books the artist who pitched it, or agrees to the artist's counter
    /// price. `price` is `b.offer` formatted as money.
    static func label(_ a: BookingAction, for b: Booking, me: String, price: String) -> String {
        guard a == .accept, me == b.venueId else { return a.label }
        return b.status == .countered ? "Agree to \(price)" : "Book \(b.artistName)"
    }

    static func status(after action: BookingAction) -> BookingStatus {
        switch action {
        case .accept: return .accepted
        case .counter: return .countered
        case .decline: return .declined
        case .cancel: return .cancelled
        }
    }
}

/// Venue-side search, done on the results of the Firestore query (published, optional genre).
enum ArtistSearch {
    static func filter(_ artists: [ArtistProfile], text: String = "", city: String = "", maxPrice: Double? = nil,
                       kind: ArtistKind? = nil, blocked: Set<String> = []) -> [ArtistProfile] {
        let words = text.searchKey.split(separator: " ").map(String.init)
        let cityKey = city.searchKey
        let hits = artists.filter { a in
            guard a.published, !blocked.contains(a.id) else { return false }
            if let kind, !a.roles.contains(kind) { return false }
            if let maxPrice, maxPrice > 0, a.minPrice > maxPrice { return false }
            let hay = ([a.name, a.bio, a.city] + a.roles.map(\.label) + a.genres + a.services.map(\.name)).joined(separator: " ").searchKey
            return words.allSatisfy { hay.contains($0) }
        }
        // Artists in the venue's city first, then the most recently updated.
        return hits.sorted { x, y in
            let xl = !cityKey.isEmpty && x.city.searchKey.contains(cityKey)
            let yl = !cityKey.isEmpty && y.city.searchKey.contains(cityKey)
            if xl != yl { return xl }
            return x.updatedAt > y.updatedAt
        }
    }
}

/// What goes into the artist's gig tracker when a booking is accepted.
struct GigImport: Equatable {
    var bookingId: String
    var date: Date
    var venue: String
    var address: String
    var latitude: Double?
    var longitude: Double?
    var pay: Double
    var loadIn: Date?
    var setMinutes: Int
    var contactName: String
    var contactPhone: String
    var contactEmail: String
    var notes: String

    init(_ b: Booking) {
        bookingId = b.id
        date = b.date
        // A label's show: the room's name, and the label in brackets so the artist knows who booked it.
        venue = b.byLabel ? (b.whereName.isEmpty ? b.venueName : "\(b.whereName) (\(b.venueName))") : b.venueName
        address = b.venueAddress
        latitude = b.venueLatitude
        longitude = b.venueLongitude
        pay = b.offer
        loadIn = b.loadIn
        setMinutes = b.setMinutes
        contactName = b.venueContactName
        contactPhone = b.venuePhone
        contactEmail = b.venueEmail
        notes = b.serviceName.isEmpty ? "Booked through Artist Sphere." : "Booked through Artist Sphere: \(b.serviceName)."
    }
}

/// The gig agreement: everything both sides agreed to, written out so it can be read, saved and
/// shared. It states only what the app actually holds and enforces; it invents no extra terms.
enum GigAgreement {
    /// What the venue provides, from its profile.
    struct Room: Equatable {
        var stage = ""
        var soundSystem = ""
        var backline = ""
        var capacity = 0

        init(stage: String = "", soundSystem: String = "", backline: String = "", capacity: Int = 0) {
            self.stage = stage
            self.soundSystem = soundSystem
            self.backline = backline
            self.capacity = capacity
        }

        init(_ v: VenueProfile) {
            self.init(stage: v.stage, soundSystem: v.soundSystem, backline: v.backline, capacity: v.capacity)
        }

        /// Label and value pairs, empty ones left out.
        var lines: [(String, String)] {
            var out = [("Stage", stage), ("Sound", soundSystem), ("Backline", backline)]
                .map { ($0.0, $0.1.trimmed) }
                .filter { !$0.1.isEmpty }
            if capacity > 0 { out.append(("Capacity", "\(capacity)")) }
            return out
        }
    }

    /// Plain text for sharing or printing. `money` formats the pay (the app's currency formatter).
    static func text(_ b: Booking, room: Room?, money: (Double) -> String,
                     calendar: Calendar = .current, locale: Locale = .current) -> String {
        func formatter(_ template: String) -> DateFormatter {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.locale = locale
            f.setLocalizedDateFormatFromTemplate(template)
            return f
        }
        let day = formatter("EEEEMMMMdyyyy")
        let time = formatter("jmm")
        let t = { (d: Date) in time.string(from: d) }

        let headline = b.byLabel
            ? "\(b.artistName) for \(b.venueName)" + (b.whereName.isEmpty ? "" : " at \(b.whereName)")
            : "\(b.artistName) at \(b.venueName)"
        var lines = ["GIG AGREEMENT", headline, ""]
        lines.append("Date: \(day.string(from: b.date))")
        let place = [b.byLabel ? b.whereName : "", b.venueAddress.trimmed].filter { !$0.isEmpty }.joined(separator: ", ")
        if !place.isEmpty { lines.append("Where: \(place)") }
        if let l = b.loadIn { lines.append("Load-in: \(t(l))") }
        if b.setMinutes > 0 {
            let end = b.date.addingTimeInterval(TimeInterval(b.setMinutes * 60))
            lines.append("Set: \(t(b.date))-\(t(end)) (\(GigPlan.setLength(b.setMinutes)))")
        } else {
            lines.append("Set starts: \(t(b.date))")
        }
        if !b.serviceName.trimmed.isEmpty { lines.append("Service: \(b.serviceName.trimmed)") }
        lines.append("Pay: \(money(b.offer)), paid by \(b.venueName) through Artist Sphere. \(b.artistName) keeps the full amount; \(b.byLabel ? "the label" : "the venue") covers the service fee.")
        if let room, !room.lines.isEmpty {
            lines += ["", "The venue provides"]
            lines += room.lines.map { "\($0.0): \($0.1)" }
        }
        let contact = [b.venueContactName, b.venuePhone, b.venueEmail].map(\.trimmed).filter { !$0.isEmpty }
        if !contact.isEmpty { lines += ["", (b.byLabel ? "Label contact: " : "Venue contact: ") + contact.joined(separator: " · ")] }
        lines += ["", "Changes: only by a counter offer in Artist Sphere that the other side agrees to.",
                  "Cancelling: either side can cancel in Artist Sphere before the show, and says why in a message.",
                  "", "Status: \(b.status.label), last updated \(day.string(from: b.updatedAt))."]
        return lines.joined(separator: "\n").replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

enum Links {
    /// A web link from what someone typed: a full URL, a bare domain, or (for social sites) a handle.
    static func url(_ s: String, handleBase: String? = nil) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if let base = handleBase, !t.contains("/"), !t.contains(".") || t.hasPrefix("@") {
            t = base + t.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        }
        if !t.lowercased().hasPrefix("http://") && !t.lowercased().hasPrefix("https://") { t = "https://" + t }
        guard let u = URL(string: t), let host = u.host, host.contains(".") else { return nil }
        return u
    }

    static func instagram(_ s: String) -> URL? { url(s, handleBase: "https://instagram.com/") }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func clipped(_ n: Int) -> String { String(trimmed.prefix(n)) }

    /// Lowercased, accents removed, for matching ("Café" finds "cafe").
    var searchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
