import SwiftUI

// MARK: Followers and following (the header counts and Follow button are in ProfileGrid.swift)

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
        List(shown) { f in Group {
            let followers = mode == .followers
            NavigationLink {
                ProfileScreen(uid: followers ? f.follower : f.target, role: followers ? f.followerRole : f.targetRole)
            } label: {
                HStack(spacing: 12) {
                    Avatar(url: followers ? f.followerPhotoURL : f.targetPhotoURL, name: followers ? f.followerName : f.targetName, size: 40)
                    VStack(alignment: .leading) {
                        Text(followers ? f.followerName : f.targetName).font(.ui(.headline))
                        Text((followers ? f.followerRole : f.targetRole).label).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    }
                }
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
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

// MARK: Reviews (the profile's Reviews tab is in ProfileGrid.swift)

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

/// A profile's average out of 5, as five stars with halves ("star.leadinghalf.filled"). With no
/// reviews yet it's five empty stars.
struct RatingStars: View {
    let rating: RatingSummary
    var font: Font = .caption

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: symbol(i))
            }
        }
        .font(font)
        .foregroundStyle(.yellow)
        .accessibilityElement()
        .accessibilityLabel(rating.count == 0 ? "No reviews yet" : "\(rating.short) out of 5 stars from \(rating.count) \(rating.count == 1 ? "review" : "reviews")")
    }

    private func symbol(_ i: Int) -> String {
        guard rating.count > 0 else { return "star" }
        let halves = Int((rating.average * 2).rounded()) // nearest half star
        if halves >= i * 2 { return "star.fill" }
        if halves == i * 2 - 1 { return "star.leadinghalf.filled" }
        return "star"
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
                Text(review.reviewerName).font(.ui(.subheadline).bold())
                Spacer()
                Text(review.at.formatted(date: .abbreviated, time: .omitted)).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            }
            if !review.text.isEmpty { Text(review.text).font(.ui(.subheadline)) }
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
        Form { Group {
            Section {
                HStack(spacing: 10) {
                    ForEach(1...5, id: \.self) { i in
                        Button {
                            stars = i
                        } label: {
                            Image(systemName: i <= stars ? "star.fill" : "star").font(.ui(.title))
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
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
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
        Form { Group {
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
                Text("Say who you are and why you'd fit the room; your profile links your mixes. \(venue.name) can book you, decline or send a counter offer.")
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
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
                error = "\(venue.name) isn't on Artist Sphere anymore."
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

// MARK: Discover (artists, labels and fans): venues, artists and labels, the ones in your city first

struct DiscoverView: View {
    enum Tab: String, CaseIterable { case venues = "Venues", artists = "Artists", labels = "Labels" }

    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var tab = Tab.venues
    @State private var text = ""
    @State private var venues: [VenueProfile] = []
    @State private var artists: [ArtistProfile] = []
    @State private var labels: [LabelProfile] = []
    /// Labels tab: only labels taking demos.
    @State private var demosOnly = false
    /// Labels open on Artists (who they book and sign); everyone else on the venue map.
    @State private var pickedStartTab = false
    @State private var loadedTabs: Set<Tab> = []
    @State private var loading = false
    @State private var error: String?
    /// Venues on a map (VenueMapView), which is what Discover opens to. The toolbar button switches
    /// to the list.
    @State private var onMap = true
    @State private var filter = DiscoverFilter()
    @State private var showFilter = false
    /// Average stars per profile, loaded the first time the filter needs them.
    @State private var ratings: [String: RatingSummary] = [:]
    @State private var ratingsLoaded = false

    /// Pushed from Home's search button, inside Home's navigation stack.
    var embedded = false

    var body: some View {
        if embedded {
            discoverList
        } else {
            NavigationStack { discoverList.appRoutes() }
        }
    }

    @ViewBuilder private var discoverList: some View {
        // Fans have no profile, so their city is the private one on their account.
        let city = session.role == .fan ? session.city : social.me?.city ?? ""
        Group {
          if tab == .venues && onMap {
            VStack(spacing: 8) {
                PillPicker(selection: $tab, options: Tab.allCases) { $0.rawValue }
                    .padding(.horizontal)
                VenueMapView(venues: shownVenues(city), city: city)
            }
          } else {
            List { Group {
                if session.role == .fan {
                    Section {
                        CityField()
                    } header: {
                        Text("Near you")
                    } footer: {
                        Text(city.isEmpty ? "Add your city to see venues and artists there first." : "Venues and artists in \(city) come first.")
                    }
                }
                Section {
                    PillPicker(selection: $tab, options: Tab.allCases) { $0.rawValue }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    filterSummary
                }
                if tab == .labels {
                    Section {
                        Toggle("Taking demos", isOn: $demosOnly)
                    }
                    let shown = shownLabels(city)
                    if shown.isEmpty && !loading {
                        ContentUnavailableView("No labels found", systemImage: "opticaldisc",
                                               description: Text(error ?? "Try another search. Labels are new on Artist Sphere, and more join every week."))
                    }
                    if let top = shown.first {
                        // The first result as a big picture card (branding/redesign/board.png).
                        FeatureCard(title: top.name, subtitle: [top.kind.label, top.city, top.genres.prefix(2).joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · "), url: top.photoURL, tag: top.acceptingDemos ? "Taking demos" : "Featured", tagColor: top.acceptingDemos ? .laserCyan : .brand, action: "View")
                            .background(NavigationLink("", destination: LabelProfileView(label: top)).opacity(0))
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(shown.dropFirst()) { l in
                        NavigationLink { LabelProfileView(label: l) } label: { LabelRow(label: l) }
                    }
                } else if tab == .venues {
                    let shown = shownVenues(city)
                    if shown.isEmpty && !loading {
                        ContentUnavailableView("No venues found", systemImage: "building.2",
                                               description: Text(error ?? "Try changing the filter or search. New venues join every week."))
                    }
                    if let top = shown.first {
                        // The first result as a big picture card (branding/redesign/board.png).
                        VenueFeatureCard(venue: top)
                            .background(NavigationLink("", destination: VenueProfileView(venue: top)).opacity(0))
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(shown.dropFirst()) { v in
                        NavigationLink { VenueProfileView(venue: v) } label: { VenueRow(venue: v) }
                    }
                } else {
                    let shown = shownArtists(city)
                    if shown.isEmpty && !loading {
                        ContentUnavailableView("No artists found", systemImage: "music.mic",
                                               description: Text(error ?? "Try changing the filter or search."))
                    }
                    if let top = shown.first {
                        // The first result as a big picture card (branding/redesign/board.png).
                        FeatureCard(title: top.name, subtitle: [top.rolesLabel, top.city, top.minPrice > 0 ? "from \(money(top.minPrice))" : ""].filter { !$0.isEmpty }.joined(separator: " · "), url: top.photoURL, tag: "Featured", tagColor: .brand, action: "View")
                            .background(NavigationLink("", destination: ArtistProfileView(artist: top)).opacity(0))
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(shown.dropFirst()) { a in
                        NavigationLink { ArtistProfileView(artist: a) } label: { ArtistRow(artist: a) }
                    }
                }
                }
                .listRowBackground(Color.raised.opacity(0.85)).listRowSeparatorTint(Color.border)
            }
            .scrollContentBackground(.hidden)
            .background(Afterglow())
            .overlay { if loading && venues.isEmpty && artists.isEmpty && labels.isEmpty { ProgressView() } }
            .refreshable { await load() }
          }
        }
            .searchable(text: $text, prompt: Text(tab == .venues ? "Venue, city or genre" : tab == .labels ? "Label, city, genre or artist" : "Name, genre or style"))
            .tabRootTitle("Discover", hidden: !embedded)
            .toolbar {
                // Labels are searched by name, city, genre and roster, with the Taking demos switch.
                if tab != .labels {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showFilter = true } label: {
                            let n = filter.activeCount(artists: tab == .artists)
                            Label(n > 0 ? "Filter (\(n))" : "Filter",
                                  systemImage: n > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        }
                    }
                }
                if tab == .venues {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { onMap.toggle() } label: {
                            Label(onMap ? "List" : "Map", systemImage: onMap ? "list.bullet" : "map")
                        }
                    }
                }
            }
            // Each tab loads once, not again every time you come back from a profile (that reload
            // jumped the list back to the top). Pull down to refresh.
            .task(id: tab) { if !loadedTabs.contains(tab) { await load() } }
            .onAppear {
                if !pickedStartTab {
                    pickedStartTab = true
                    if session.role == .label { tab = .artists }
                }
            }
            .sheet(isPresented: $showFilter) {
                DiscoverFilterSheet(filter: $filter, artists: tab == .artists)
                    .presentationDetents([.medium, .large])
            }
            .task(id: filter.needsRatings) { await loadRatingsIfNeeded() }
    }

    private func shownVenues(_ city: String) -> [VenueProfile] {
        filter.apply(venues: VenueSearch.filter(venues, text: text, city: city, kind: filter.venueKind, blocked: session.blocked),
                     ratings: ratings)
    }

    private func shownLabels(_ city: String) -> [LabelProfile] {
        LabelSearch.filter(labels, text: text, city: city, demosOnly: demosOnly,
                           blocked: session.blocked.union([session.uid ?? ""]))
    }

    private func shownArtists(_ city: String) -> [ArtistProfile] {
        let hidden = session.blocked.union([session.uid ?? ""])
        return filter.apply(artists: ArtistSearch.filter(artists, text: text, city: city, blocked: hidden), ratings: ratings)
    }

    /// One line under the tabs saying what's filtered, with a way to clear it.
    @ViewBuilder private var filterSummary: some View {
        let n = filter.activeCount(artists: tab == .artists)
        if tab != .labels && (n > 0 || filter.sort != .recommended) {
            HStack {
                Button { showFilter = true } label: {
                    Label(n > 0 ? "\(n) filter\(n == 1 ? "" : "s") on" : filter.sort.label,
                          systemImage: "line.3.horizontal.decrease.circle.fill")
                }
                Spacer()
                Button("Clear") { filter = DiscoverFilter() }.foregroundStyle(Color.textSecondary)
            }
            .buttonStyle(.borderless)
        }
    }

    private func loadRatingsIfNeeded() async {
        guard filter.needsRatings, !ratingsLoaded else { return }
        if let r = try? await Social.ratingsBySubject() {
            ratings = r
            ratingsLoaded = true
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            switch tab {
            case .venues: venues = try await Social.venues()
            case .artists: artists = try await Market.artists(genre: nil)
            case .labels: labels = try await Social.labels()
            }
            loadedTabs.insert(tab)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Discover's first venue as a big picture card.
struct VenueFeatureCard: View {
    let venue: VenueProfile

    var body: some View {
        FeatureCard(title: venue.name,
                    subtitle: [venue.kind.label, venue.city, venue.capacity > 0 ? "\(venue.capacity) cap" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                    url: venue.photoURL, tag: "Featured", tagColor: .brand, action: "View")
    }
}

struct VenueRow: View {
    let venue: VenueProfile

    var body: some View {
        HStack(spacing: 12) {
            // Their own picture; venues made from public listings got one saved from their website
            // (tools/venue-photos.mjs).
            Thumb(url: venue.photoURL, name: venue.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(venue.name).font(.display(15, .bold, relativeTo: .headline)).lineLimit(1)
                Text([venue.kind.label, venue.city, venue.isUnclaimed ? "Not on Artist Sphere yet" : ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                if !venue.genres.isEmpty {
                    Text(venue.genres.prefix(3).joined(separator: ", ")).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if venue.capacity > 0 { Text("\(venue.capacity) CAP").font(.mono(11, .medium, relativeTo: .caption)).foregroundStyle(Color.textSecondary) }
                if !venue.typicalPay.isEmpty { Text(venue.typicalPay).font(.mono(12, .semibold, relativeTo: .caption)).lineLimit(1) }
            }
        }
    }
}

/// Discover's filter: sort, rating, genre, price and type for artists; pay, type and size for venues.
struct DiscoverFilterSheet: View {
    @Binding var filter: DiscoverFilter
    let artists: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { Group {
                Section("Sort by") {
                    Picker("Sort", selection: $filter.sort) {
                        ForEach(DiscoverFilter.Sort.allCases, id: \.self) { Text(sortLabel($0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Reviews") {
                    Picker("Rating", selection: $filter.minRating) {
                        ForEach(DiscoverFilter.ratingChoices, id: \.self) { r in
                            Text(r == 0 ? "Any rating" : "\(r.formatted()) stars and up").tag(r)
                        }
                    }
                }
                Section("Genre") {
                    Picker("Genre", selection: $filter.genre) {
                        Text("Any genre").tag(String?.none)
                        ForEach(Genres.families, id: \.name) { f in
                            Section(f.name) {
                                ForEach(f.genres, id: \.self) { g in
                                    Text(g == f.genres.first && f.genres.count > 1 ? "\(g) (all)" : g).tag(String?.some(g))
                                }
                            }
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
                if artists {
                    Section {
                        Picker("Type", selection: $filter.artistKind) {
                            Text("Any type").tag(ArtistKind?.none)
                            Section("Performers") {
                                ForEach(ArtistKind.performers, id: \.self) { Text($0.label).tag(ArtistKind?.some($0)) }
                            }
                            Section("Crew and staff") {
                                ForEach(ArtistKind.crew, id: \.self) { Text($0.label).tag(ArtistKind?.some($0)) }
                            }
                            Text(ArtistKind.other.label).tag(ArtistKind?.some(.other))
                        }
                        .pickerStyle(.navigationLink)
                        TextField("Service (e.g. wedding, 3 hours, open bar)", text: $filter.service)
                    } header: {
                        Text("Service needed")
                    }
                    Section("Price") {
                        Picker("Starting price", selection: $filter.maxPrice) {
                            ForEach(DiscoverFilter.priceChoices, id: \.self) { p in
                                Text(p == 0 ? "Any price" : "Up to \(money(p))").tag(p)
                            }
                        }
                    }
                } else {
                    Section("Venue") {
                        Picker("Type", selection: $filter.venueKind) {
                            Text("Any type").tag(VenueKind?.none)
                            ForEach(VenueKind.allCases, id: \.self) { Text($0.label).tag(VenueKind?.some($0)) }
                        }
                        Picker("Size", selection: $filter.minCapacity) {
                            ForEach(DiscoverFilter.capacityChoices, id: \.self) { c in
                                Text(c == 0 ? "Any size" : "Holds \(c)+").tag(c)
                            }
                        }
                        Picker("Pays", selection: $filter.minPay) {
                            ForEach(DiscoverFilter.payChoices, id: \.self) { p in
                                Text(p == 0 ? "Any pay" : "\(money(p))+ a gig").tag(p)
                            }
                        }
                    }
                }
                }
                .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { filter = DiscoverFilter() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold()
                }
            }
        }
    }

    /// Venues don't have a price; their sort is by what they pay.
    private func sortLabel(_ s: DiscoverFilter.Sort) -> String {
        guard !artists else { return s.label }
        switch s {
        case .priceLow: return "Pay: low to high"
        case .priceHigh: return "Pay: high to low"
        default: return s.label
        }
    }
}
