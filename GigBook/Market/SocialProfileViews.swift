import SwiftUI

// MARK: Followers, following, rating and the Follow button

struct SocialStats: View {
    @ObservedObject var stats: ProfileSocial
    let target: Identity
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var working = false
    @State private var error: String?

    private var isFollowing: Bool { social.following.contains(target.uid) }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                Button { stats.showing = .followers } label: { stat("\(stats.followers)", stats.followers == 1 ? "Follower" : "Followers") }
                Button { stats.showing = .following } label: { stat("\(stats.followingCount)", "Following") }
                let r = stats.rating
                stat(r.count == 0 ? "–" : "\(r.short) ★", r.count == 1 ? "1 review" : "\(r.count) reviews")
            }
            .buttonStyle(.borderless)
            if session.uid != target.uid {
                HStack {
                    if isFollowing {
                        Button { Task { await toggle() } } label: { Text("Following").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                            .disabled(working)
                    } else {
                        Button { Task { await toggle() } } label: { Label("Follow", systemImage: "plus").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                            .disabled(working)
                    }
                    MessageButton(stats: stats)
                }
            }
        }
        .alert("Giga", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit().foregroundStyle(.primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggle() async {
        working = true
        defer { working = false }
        do {
            let now = try await social.toggleFollow(target)
            stats.followers = max(0, stats.followers + (now ? 1 : -1))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct FollowList: View {
    enum Mode: String, Hashable, Identifiable {
        case followers, following
        var id: String { rawValue }
    }

    let uid: String
    let mode: Mode
    @EnvironmentObject private var session: Session
    @State private var list: [Follow] = []
    @State private var loaded = false

    var body: some View {
        let shown = list.filter { !session.blocked.contains(mode == .followers ? $0.follower : $0.target) }
        List(shown) { f in
            let followers = mode == .followers
            NavigationLink {
                ProfileScreen(uid: followers ? f.follower : f.target, role: followers ? f.followerRole : f.targetRole)
            } label: {
                HStack(spacing: 12) {
                    Avatar(url: followers ? f.followerPhotoURL : f.targetPhotoURL, name: followers ? f.followerName : f.targetName, size: 40)
                    VStack(alignment: .leading) {
                        Text(followers ? f.followerName : f.targetName).font(.headline)
                        Text((followers ? f.followerRole : f.targetRole).label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if shown.isEmpty {
                ContentUnavailableView(mode == .followers ? "No followers yet" : "Not following anyone yet", systemImage: "person.2")
            }
        }
        .navigationTitle(mode == .followers ? "Followers" : "Following")
        .task {
            if mode == .followers {
                list = (try? await Social.followers(of: uid)) ?? []
            } else {
                list = (try? await Social.following(of: uid)) ?? []
            }
            loaded = true
        }
    }
}

// MARK: Posts and reviews on a profile

/// The Posts and Reviews sections at the bottom of a profile's List.
struct ProfileActivity: View {
    @ObservedObject var stats: ProfileSocial
    @EnvironmentObject private var session: Session

    var body: some View {
        let posts = stats.posts.filter { !session.blocked.contains($0.authorId) }
        Section("Posts") {
            if posts.isEmpty {
                Text(stats.loaded ? "No posts yet." : "Loading...").foregroundStyle(.secondary)
            }
            ForEach(posts) { p in
                NavigationLink {
                    PostDetail(post: p)
                } label: {
                    PostCard(post: p, style: .compact)
                }
            }
        }
        Section {
            if stats.reviews.isEmpty {
                Text(stats.loaded ? "No reviews yet. Reviews come from artists and venues after a gig booked on Giga." : "Loading...")
                    .foregroundStyle(.secondary)
            }
            ForEach(stats.reviews) { ReviewRow(review: $0) }
        } header: {
            let r = stats.rating
            Text(r.count == 0 ? "Reviews" : "Reviews · \(r.short) ★ from \(r.count)")
        }
    }
}

struct Stars: View {
    let value: Int
    var font: Font = .caption

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= value ? "star.fill" : "star")
            }
        }
        .font(font)
        .foregroundStyle(.yellow)
        .accessibilityElement()
        .accessibilityLabel("\(value) out of 5 stars")
    }
}

struct ReviewRow: View {
    let review: Review
    @EnvironmentObject private var session: Session
    @State private var reporting = false
    @State private var reason = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Stars(value: review.stars)
                Text(review.reviewerName).font(.subheadline.bold())
                Spacer()
                Text(review.at.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
            }
            if !review.text.isEmpty { Text(review.text).font(.subheadline) }
        }
        .contextMenu {
            if review.reviewer != session.uid {
                Button("Report review", systemImage: "flag") { reporting = true }
            }
        }
        .alert("Report this review", isPresented: $reporting) {
            TextField("What's wrong?", text: $reason)
            Button("Send report") {
                Task {
                    if let uid = session.uid {
                        try? await Market.report(review.reviewer, kind: "review:\(review.id)", reason: reason, by: uid)
                    }
                    reason = ""
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Rating the other side after a booked gig.
struct ReviewForm: View {
    let booking: Booking
    var onDone: (Review) -> Void
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var stars = 5
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        let me = session.uid ?? ""
        Form {
            Section {
                HStack(spacing: 10) {
                    ForEach(1...5, id: \.self) { i in
                        Button {
                            stars = i
                        } label: {
                            Image(systemName: i <= stars ? "star.fill" : "star").font(.title)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.yellow)
                    }
                }
                .frame(maxWidth: .infinity)
                TextField("How did it go? (optional)", text: $text, axis: .vertical)
                    .lineLimit(3...8)
            } header: {
                Text("Rate \(booking.otherName(of: me))")
            } footer: {
                Text("Shows on their profile with your name. Be fair: other artists and venues use it to decide who to work with.")
            }
        }
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else { Button("Post") { Task { await send() } } }
            }
        }
        .alert("Couldn't post the review", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send() async {
        guard let me = session.uid, let r = Review.make(for: booking, by: me, stars: stars, text: text) else { return }
        sending = true
        defer { sending = false }
        do {
            try await Social.leave(r)
            onDone(r)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: An artist asking a venue for a gig

struct PitchForm: View {
    let venue: VenueProfile
    /// The venue's gig opening this answers, if any.
    var opening: Post?
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var me: ArtistProfile?
    @State private var serviceID = ""
    @State private var date: Date
    @State private var setMinutes: Int
    @State private var offer: Double
    @State private var message = ""
    @State private var sending = false
    @State private var error: String?

    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    init(venue: VenueProfile, opening: Post? = nil) {
        self.venue = venue
        self.opening = opening
        _date = State(initialValue: opening?.gigDate ?? GigsView.nextShowTime())
        _setMinutes = State(initialValue: opening?.setMinutes ?? 60)
        _offer = State(initialValue: opening?.pay ?? 0)
    }

    var body: some View {
        Form {
            Section {
                if let me, !me.services.isEmpty {
                    Picker("Service", selection: $serviceID) {
                        ForEach(me.services) { Text("\($0.name) · \(priceText($0.price))").tag($0.id) }
                    }
                    .onChange(of: serviceID) { _, id in
                        guard opening == nil, let s = me.services.first(where: { $0.id == id }) else { return }
                        setMinutes = s.minutes
                        if s.price > 0 { offer = s.price }
                    }
                }
                DatePicker("Set starts", selection: $date, in: Date()...)
                Stepper(value: $setMinutes, in: 0...720, step: 15) {
                    LabeledContent("Set length", value: setMinutes == 0 ? "Not set" : GigPlan.setLength(setMinutes))
                }
                LabeledContent(opening == nil ? "Your price" : "Pay") {
                    TextField("0", value: $offer, format: .currency(code: currency))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text(opening == nil ? "Play at \(venue.name)" : "\(venue.name)'s gig opening")
            }
            Section {
                TextEditor(text: $message).frame(minHeight: 100)
            } header: {
                Text("Message")
            } footer: {
                Text("Say who you are and why you'd fit the room; your profile links your mixes. \(venue.name) can accept, decline or send a counter offer.")
            }
        }
        .navigationTitle(opening == nil ? "Ask to play" : "I'm interested")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if sending { ProgressView() } else { Button("Send") { Task { await send() } }.disabled(offer < 0) }
            }
        }
        .task {
            guard let uid = session.uid else { return }
            me = try? await Market.artist(uid)
            if let s = me?.services.first {
                serviceID = s.id
                if opening == nil {
                    setMinutes = s.minutes
                    if s.price > 0 { offer = s.price }
                }
            }
        }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send() async {
        guard let uid = session.uid else { return }
        sending = true
        defer { sending = false }
        do {
            guard let a = try await Market.artist(uid), a.problems.isEmpty else {
                error = "Set up your artist profile first (Profile tab), so \(venue.name) can see who you are and hear your stuff."
                return
            }
            // The venue's details as they are now; the database rules check they match its profile.
            guard let v = try await Market.venue(venue.id) else {
                error = "\(venue.name) isn't on Giga anymore."
                return
            }
            let service = a.services.first { $0.id == serviceID }
            let b = Booking(venueId: v.id, artistId: uid, venueName: v.name, artistName: a.name,
                            venueAddress: v.address, venueLatitude: v.latitude, venueLongitude: v.longitude,
                            venueContactName: v.contactName, venuePhone: v.phone, venueEmail: v.email,
                            serviceName: opening != nil ? "Gig opening" : (service?.name ?? ""),
                            date: date, loadIn: nil, setMinutes: setMinutes,
                            offer: offer, status: .pending, lastBy: uid)
            try await Market.request(b, message: message)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Discover (artists): venues to play and other artists

struct DiscoverView: View {
    enum Tab: String, CaseIterable { case venues = "Venues", artists = "Artists" }

    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var tab = Tab.venues
    @State private var text = ""
    @State private var venueKind: VenueKind?
    @State private var venues: [VenueProfile] = []
    @State private var artists: [ArtistProfile] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        let city = social.me?.city ?? ""
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if tab == .venues {
                        Picker("Type", selection: $venueKind) {
                            Text("Any type").tag(VenueKind?.none)
                            ForEach(VenueKind.allCases, id: \.self) { Text($0.label).tag(VenueKind?.some($0)) }
                        }
                    }
                }
                if tab == .venues {
                    let shown = VenueSearch.filter(venues, text: text, city: city, kind: venueKind, blocked: session.blocked)
                    if shown.isEmpty && !loading {
                        ContentUnavailableView("No venues found", systemImage: "building.2",
                                               description: Text(error ?? "Try another type or search. New venues join every week."))
                    }
                    ForEach(shown) { v in
                        NavigationLink { VenueProfileView(venue: v) } label: { VenueRow(venue: v) }
                    }
                } else {
                    let hidden = session.blocked.union([session.uid ?? ""])
                    let shown = ArtistSearch.filter(artists, text: text, city: city, blocked: hidden)
                    if shown.isEmpty && !loading {
                        ContentUnavailableView("No artists found", systemImage: "music.mic",
                                               description: Text(error ?? "Try another search."))
                    }
                    ForEach(shown) { a in
                        NavigationLink { ArtistProfileView(artist: a) } label: { ArtistRow(artist: a) }
                    }
                }
            }
            .overlay { if loading && venues.isEmpty && artists.isEmpty { ProgressView() } }
            .searchable(text: $text, prompt: Text(tab == .venues ? "Venue, city or genre" : "Name, genre or style"))
            .navigationTitle("Discover")
            .refreshable { await load() }
            .task(id: tab) { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            if tab == .venues { venues = try await Social.venues() } else { artists = try await Market.artists(genre: nil) }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct VenueRow: View {
    let venue: VenueProfile

    var body: some View {
        HStack(spacing: 12) {
            Avatar(url: venue.photoURL, name: venue.name, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(venue.name).font(.headline)
                Text([venue.kind.label, venue.city].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if !venue.genres.isEmpty {
                    Text(venue.genres.prefix(3).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if venue.capacity > 0 { Text("\(venue.capacity) cap").font(.caption).foregroundStyle(.secondary) }
                if !venue.typicalPay.isEmpty { Text(venue.typicalPay).font(.caption.bold()).lineLimit(1) }
            }
        }
    }
}
