import MapKit
import PhotosUI
import SwiftUI

// MARK: Shared pieces

/// A round profile photo, or an initial when there isn't one.
/// Picks a photo and uploads it, then sets `url`.
struct PhotoRow: View {
    @Binding var url: String
    let name: String
    let uid: String
    @State private var item: PhotosPickerItem?
    @State private var uploading = false
    @State private var error: String?

    var body: some View {
        HStack(spacing: 16) {
            Avatar(url: url, name: name, size: 72)
            if Market.photosEnabled {
                PhotosPicker(selection: $item, matching: .images) {
                    Text(url.isEmpty ? "Add a photo" : "Change photo")
                }
                if uploading { ProgressView() }
            } else {
                Text("Photos are coming soon.").font(.ui(.footnote)).foregroundStyle(Color.textSecondary)
            }
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            uploading = true
            Task {
                defer { uploading = false }
                do {
                    guard let data = try await newItem.loadTransferable(type: Data.self) else { return }
                    url = try await Market.uploadPhoto(data, uid: uid)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
        .alert("Couldn't upload the photo", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }
}

/// Up to eight genres, picked from the grouped list (House, Techno, Hip-hop...), with search.
struct GenrePicker: View {
    @Binding var genres: [String]

    var body: some View {
        NavigationLink {
            GenreList(genres: $genres)
        } label: {
            LabeledContent("Genres", value: genres.isEmpty ? "None" : genres.joined(separator: ", "))
        }
    }
}

private struct GenreList: View {
    @Binding var genres: [String]
    @State private var search = ""

    private var families: [GenreFamily] {
        let key = search.searchKey
        guard !key.isEmpty else { return Genres.families }
        return Genres.families.compactMap { f in
            let hits = f.name.searchKey.contains(key) ? f.genres : f.genres.filter { $0.searchKey.contains(key) }
            return hits.isEmpty ? nil : GenreFamily(name: f.name, genres: hits)
        }
    }

    var body: some View {
        List {
            if !genres.isEmpty {
                Section("Picked (\(genres.count) of 8)") {
                    ForEach(genres, id: \.self) { row($0) }
                }
            }
            ForEach(families, id: \.name) { f in
                Section(f.name) {
                    ForEach(f.genres, id: \.self) { row($0) }
                }
            }
        }
        .searchable(text: $search, prompt: "Search genres")
        .navigationTitle("Genres (up to 8)")
    }

    private func row(_ g: String) -> some View {
        Button {
            if let i = genres.firstIndex(of: g) { genres.remove(at: i) } else if genres.count < 8 { genres.append(g) }
        } label: {
            HStack {
                Text(g).foregroundStyle(.primary)
                Spacer()
                if genres.contains(g) { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
            }
        }
        .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
    }
}

/// Genres as small capsules.
struct GenreTags: View {
    let genres: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(genres, id: \.self) { g in
                    Text(g)
                        .font(.ui(.caption).bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.brand.opacity(0.12), in: Capsule())
                }
            }
        }
    }
}

func priceText(_ p: Double) -> String { p > 0 ? money(p) : "Ask" }

/// A link button if the text makes a valid link.
struct LinkRow: View {
    let title: String
    let icon: String
    let url: URL?

    var body: some View {
        if let url {
            Link(destination: url) { Label(title, systemImage: icon) }
        }
    }
}

/// Report and block, required by App Review wherever people see each other's content.
struct ReportBlockMenu: View {
    let target: String
    let kind: String
    let name: String
    @EnvironmentObject private var session: Session
    @State private var reporting = false
    @State private var reason = ""
    @State private var done: String?

    var body: some View {
        Menu {
            Button("Report \(name)", systemImage: "flag") { reporting = true }
            Button("Block \(name)", systemImage: "hand.raised", role: .destructive) {
                Task {
                    try? await session.block(target)
                    done = "\(name) is blocked. You won't see each other's profiles or requests. Unblock in Profile → Blocked."
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .alert("Report \(name)", isPresented: $reporting) {
            TextField("What's wrong?", text: $reason)
            Button("Send report") {
                Task {
                    if let uid = session.uid { try? await Market.report(target, kind: kind, reason: reason, by: uid) }
                    reason = ""
                    done = "Thanks. The report is reviewed within 24 hours."
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Artist Sphere", isPresented: Binding(get: { done != nil }, set: { if !$0 { done = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(done ?? "")
        }
    }
}

// MARK: Artist

struct ArtistProfileEditor: View {
    let uid: String
    @State var profile: ArtistProfile
    var onSaved: (ArtistProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?
    /// The portfolio as it was saved, and what's been uploaded since this editor opened: the files
    /// to clean up after saving (removed items) or cancelling (new uploads).
    @State private var savedWork: [PortfolioItem]?
    @State private var uploaded: [PortfolioItem] = []
    /// The same for tracks.
    @State private var savedMusic: [Track]?
    @State private var uploadedTracks: [Track] = []
    @State private var uploading = false

    var body: some View {
        Form { Group {
            Section {
                PhotoRow(url: $profile.photoURL, name: profile.name, uid: uid)
                TextField(profile.isPerformer ? "Artist or band name" : "Your name or business name", text: $profile.name)
                RolePicker(roles: $profile.roles)
                CityRow(label: "City you're based in", city: profile.city) { profile.city = $0 }
                if profile.isPerformer || !profile.genres.isEmpty {
                    GenrePicker(genres: $profile.genres)
                }
            }
            Section("About") {
                TextEditor(text: $profile.bio).frame(minHeight: 100)
            }
            if Market.photosEnabled {
                MusicEditorSection(tracks: $profile.music, busy: $uploading, uid: uid) { uploadedTracks.append($0) }
                // Photos and videos go in posts now; ones added here before can still be removed.
                if !profile.work.isEmpty {
                    PortfolioEditorSection(items: $profile.work, busy: $uploading, uid: uid, canAdd: false) { uploaded.append($0) }
                }
            }
            Section {
                ForEach($profile.services) { $s in
                    NavigationLink {
                        ServiceEditor(service: $s)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.name.isEmpty ? "New service" : s.name)
                                if s.minutes > 0 { Text(GigPlan.setLength(s.minutes)).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                            }
                            Spacer()
                            Text(priceText(s.price)).monospacedDigit()
                        }
                    }
                }
                .onDelete { profile.services.remove(atOffsets: $0) }
                Button("Add a service", systemImage: "plus") { profile.services.append(Service()) }
            } header: {
                Text("Services and prices")
            } footer: {
                Text("What a venue can book you for, with a starting price. Leave the price at 0 to show \"Ask\".")
            }
            Section("Links") {
                TextField("Instagram @handle", text: $profile.instagram)
                TextField("SoundCloud link", text: $profile.soundcloud)
                TextField("Spotify link", text: $profile.spotify)
                TextField("YouTube link", text: $profile.youtube)
                TextField("Website", text: $profile.website)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
            Section {
                Toggle("Show me in venue searches", isOn: $profile.published)
            } footer: {
                Text("Turn this off to take a break from new requests. Your profile stays saved.")
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Your artist profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(uploading) }
            }
        }
        // Swiping the sheet away would skip the clean-up in cancel().
        .interactiveDismissDisabled(uploading || !uploaded.isEmpty || !uploadedTracks.isEmpty)
        .onAppear {
            if savedWork == nil { savedWork = profile.work }
            if savedMusic == nil { savedMusic = profile.music }
        }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func save() async {
        if !profile.problems.isEmpty {
            error = profile.problems.joined(separator: "\n")
            return
        }
        saving = true
        defer { saving = false }
        do {
            let saved = profile.prepared(uid: uid)
            try await Market.save(profile, uid: uid)
            let gone = Portfolio.removed(from: (savedWork ?? []) + uploaded, kept: saved.work)
            let goneTracks = Music.removed(from: (savedMusic ?? []) + uploadedTracks, kept: saved.music)
            Task {
                await Market.deletePortfolioFiles(gone, uid: uid)
                await Market.deleteTrackFiles(goneTracks, uid: uid)
            }
            onSaved(saved)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Uploads that were never saved are deleted; the saved portfolio and music stay as they were.
    private func cancel() {
        let unsaved = uploaded, unsavedTracks = uploadedTracks, owner = uid
        if !unsaved.isEmpty || !unsavedTracks.isEmpty {
            Task {
                await Market.deletePortfolioFiles(unsaved, uid: owner)
                await Market.deleteTrackFiles(unsavedTracks, uid: owner)
            }
        }
        dismiss()
    }
}

struct ServiceEditor: View {
    @Binding var service: Service
    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    var body: some View {
        Form { Group {
            TextField("Name, like \"DJ set\" or \"Full band, 3 sets\"", text: $service.name)
            Stepper(value: $service.minutes, in: 0...720, step: 15) {
                LabeledContent("Length", value: service.minutes == 0 ? "Not set" : GigPlan.setLength(service.minutes))
            }
            LabeledContent("Starting price") {
                TextField("0", value: $service.price, format: .currency(code: currency))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
            Section("Details") {
                TextEditor(text: $service.details).frame(minHeight: 80)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Service")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The buttons under your own profile's header: Edit profile and New post (like Instagram's).
struct OwnProfileButtons: View {
    let editTitle: String
    let listed: Bool
    let listedText: (on: String, off: String)
    var onEdit: () -> Void
    var onCompose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button(action: onEdit) { Text(editTitle).frame(maxWidth: .infinity) }
                    .buttonStyle(.brandOutline)
                Button(action: onCompose) { Label("New post", systemImage: "plus").frame(maxWidth: .infinity) }
                    .buttonStyle(.brandOutline)
            }
            Label(listed ? listedText.on : listedText.off, systemImage: listed ? "eye" : "eye.slash")
                .font(.ui(.caption))
                .foregroundStyle(listed ? Color.green : Color.orange)
        }
    }
}

/// An artist's profile, laid out like Instagram: posts grid, services, reviews, tagged grid, links.
/// Venues and labels see a Request booking button. `onEdit` is set on your own profile in the Profile tab.
struct ArtistProfileView: View {
    let artist: ArtistProfile
    var onEdit: (() -> Void)?
    @EnvironmentObject private var session: Session
    @StateObject private var stats: ProfileSocial
    @State private var requesting: Service?
    @State private var requestingAny = false
    @State private var composing = false

    init(artist: ArtistProfile, onEdit: (() -> Void)? = nil) {
        self.artist = artist
        self.onEdit = onEdit
        _stats = StateObject(wrappedValue: ProfileSocial(uid: artist.id))
    }

    private var isMine: Bool { session.uid == artist.id }
    private var canBook: Bool { (session.role?.books ?? false) && !isMine }

    var body: some View {
        ProfilePage(identity: artist.identity,
                    subtitle: [artist.rolesLabel, artist.city].filter { !$0.isEmpty }.joined(separator: " · "),
                    headline: artist.minPrice > 0 ? "From \(money(artist.minPrice))" : "",
                    bio: artist.bio, genres: artist.genres, work: artist.work, workTitle: "Work", music: artist.music, stats: stats,
                    live: artist.published && !artist.services.isEmpty ? "Taking bookings" : nil) {
            if isMine {
                if let onEdit {
                    OwnProfileButtons(editTitle: "Edit profile", listed: artist.published,
                                      listedText: ("Listed in venue searches", "Hidden from venue searches"),
                                      onEdit: onEdit, onCompose: { composing = true })
                }
            } else {
                FollowButtons(stats: stats, target: artist.identity)
                if canBook {
                    Button {
                        requestingAny = true
                    } label: {
                        Label("Request a booking", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                }
            }
        } services: {
            services
        } about: {
            about
        }
        .onNewPost { composing = true }
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isMine {
                SaveProfileButton(identity: artist.identity)
                ReportBlockMenu(target: artist.id, kind: "artist", name: artist.name)
            }
        }
        // Once, not again each time you come back from a post or event (that reload redrew the
        // grid under you and could jump the page). Pull down to refresh.
        .task { if !stats.loaded { await stats.load(blocked: session.blocked) } }
        .refreshable { await stats.load(blocked: session.blocked) }
        .navigationDestination(item: $stats.showing) { mode in
            FollowList(uid: artist.id, mode: mode)
        }
        .navigationDestination(isPresented: $stats.messaging) {
            ChatOpener(target: artist.identity)
        }
        .sheet(item: $requesting) { s in
            NavigationStack { BookingRequestForm(artist: artist, service: s) }
        }
        .sheet(isPresented: $requestingAny) {
            NavigationStack { BookingRequestForm(artist: artist, service: artist.services.first) }
        }
        .sheet(isPresented: $composing) {
            NavigationStack {
                ComposeView { posted in
                    stats.added(posted)
                    stats.tab = .posts
                }
            }
        }
    }

    @ViewBuilder private var services: some View {
        if artist.services.isEmpty {
            ContentUnavailableView(isMine ? "List your services" : "No services listed", systemImage: "tag",
                                   description: Text(isMine ? "Add what you offer and your prices in Edit profile. Venues and labels can tap one to book it."
                                                            : "\(artist.name) hasn't listed services and prices yet."))
                .padding(.top, 4)
        } else {
            AboutSection(canBook ? "Tap one to book it" : "Services and prices") {
                ForEach(artist.services) { s in
                    Button {
                        if canBook { requesting = s }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(s.name).font(.ui(.headline)).foregroundStyle(.primary)
                                Spacer()
                                Text(priceText(s.price)).monospacedDigit().foregroundStyle(.primary)
                            }
                            if s.minutes > 0 { Text(GigPlan.setLength(s.minutes)).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                            if !s.details.isEmpty { Text(s.details).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canBook)
                    if s.id != artist.services.last?.id { Divider() }
                }
            }
        }
    }

    @ViewBuilder private var about: some View {
        let links = [Links.instagram(artist.instagram), Links.url(artist.soundcloud), Links.url(artist.spotify),
                     Links.url(artist.youtube), Links.url(artist.website)]
        if links.contains(where: { $0 != nil }) {
            AboutSection("Listen and follow") {
                LinkRow(title: "Instagram", icon: "camera", url: links[0])
                LinkRow(title: "SoundCloud", icon: "waveform", url: links[1])
                LinkRow(title: "Spotify", icon: "music.note", url: links[2])
                LinkRow(title: "YouTube", icon: "play.rectangle", url: links[3])
                LinkRow(title: "Website", icon: "globe", url: links[4])
            }
        }
        if !links.contains(where: { $0 != nil }) {
            Text("Nothing here yet.").foregroundStyle(Color.textSecondary)
        }
    }
}

// MARK: Venue

struct VenueProfileEditor: View {
    let uid: String
    @State var profile: VenueProfile
    var onSaved: (VenueProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?
    @State private var pickingPlace = false
    /// As in ArtistProfileEditor: the saved portfolio and this session's uploads, for clean-up.
    @State private var savedWork: [PortfolioItem]?
    @State private var uploaded: [PortfolioItem] = []
    @State private var uploading = false

    var body: some View {
        Form { Group {
            Section {
                PhotoRow(url: $profile.photoURL, name: profile.name, uid: uid)
                TextField("Venue name", text: $profile.name)
                Picker("Type", selection: $profile.kind) {
                    ForEach(VenueKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Button {
                    pickingPlace = true
                } label: {
                    VStack(alignment: .leading) {
                        Text(profile.address.isEmpty ? "Find the address on Apple Maps" : profile.address)
                        if !profile.city.isEmpty { Text(profile.city).font(.ui(.caption)).foregroundStyle(Color.textSecondary) }
                    }
                }
                TextField("City", text: $profile.city)
                LabeledContent("Capacity") {
                    TextField("0", value: $profile.capacity, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                GenrePicker(genres: $profile.genres)
            }
            Section("About the room") {
                TextEditor(text: $profile.about).frame(minHeight: 80)
            }
            if Market.photosEnabled {
                PortfolioEditorSection(items: $profile.work, busy: $uploading, uid: uid, role: .venue) { uploaded.append($0) }
            }
            Section("Stage and gear") {
                TextField("Stage (size, riser, DJ booth...)", text: $profile.stage, axis: .vertical)
                TextField("Sound system (PA, mixer, monitors)", text: $profile.soundSystem, axis: .vertical)
                TextField("Backline (drums, amps, decks, CDJs)", text: $profile.backline, axis: .vertical)
            }
            Section("Booking") {
                TextField("Music nights (e.g. Thu-Sat, 9 pm-2 am)", text: $profile.hours)
                TextField("Typical pay (e.g. $200-400 + bar tab)", text: $profile.typicalPay)
            }
            Section {
                TextField("Booking contact name", text: $profile.contactName)
                    .textContentType(.name)
                TextField("Phone", text: $profile.phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                TextField("Email", text: $profile.email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Website", text: $profile.website)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Instagram @handle", text: $profile.instagram)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Contact")
            } footer: {
                Text("Shown to artists on Artist Sphere.")
            }
            Section {
                Toggle("Show the venue to artists", isOn: $profile.published)
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .navigationTitle("Your venue")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(uploading) }
            }
        }
        .interactiveDismissDisabled(uploading || !uploaded.isEmpty)
        .onAppear { if savedWork == nil { savedWork = profile.work } }
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(prompt: "Find your venue") { p in
                if profile.name.isEmpty { profile.name = p.name }
                profile.address = p.address
                if !p.city.isEmpty { profile.city = p.city }
                profile.latitude = p.latitude
                profile.longitude = p.longitude
            }
        }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func save() async {
        if !profile.problems.isEmpty {
            error = profile.problems.joined(separator: "\n")
            return
        }
        saving = true
        defer { saving = false }
        do {
            let saved = profile.prepared(uid: uid)
            try await Market.save(profile, uid: uid)
            let gone = Portfolio.removed(from: (savedWork ?? []) + uploaded, kept: saved.work)
            Task { await Market.deletePortfolioFiles(gone, uid: uid) }
            onSaved(saved)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func cancel() {
        let unsaved = uploaded, owner = uid
        if !unsaved.isEmpty { Task { await Market.deletePortfolioFiles(unsaved, uid: owner) } }
        dismiss()
    }
}

/// Shown on a venue page we made from public listings, in place of the follow, message and
/// request buttons, until the venue claims it.
struct UnclaimedVenueNote: View {
    /// "venue" or "label".
    var who = "venue"
    var opens = "Requests and messages open"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Not on Artist Sphere yet", systemImage: "clock").font(.ui(.subheadline).bold())
            Text("We made this page from public listings. \(opens) once the \(who) claims it. Until then, reach them with the contact details below.")
                .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.textSecondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A venue's page, laid out like Instagram, with its contact details and location under About.
/// `onEdit` is set on your own page in the Profile tab.
struct VenueProfileView: View {
    let venue: VenueProfile
    var onEdit: (() -> Void)?
    @EnvironmentObject private var session: Session
    @StateObject private var stats: ProfileSocial
    @State private var pitching = false
    @State private var composing = false

    init(venue: VenueProfile, onEdit: (() -> Void)? = nil) {
        self.venue = venue
        self.onEdit = onEdit
        _stats = StateObject(wrappedValue: ProfileSocial(uid: venue.id))
    }

    private var isMine: Bool { session.uid == venue.id }

    var body: some View {
        ProfilePage(identity: venue.identity,
                    subtitle: [venue.kind.label, venue.city].filter { !$0.isEmpty }.joined(separator: " · "),
                    headline: venue.capacity > 0 ? "Capacity \(venue.capacity)" : "",
                    bio: venue.about, genres: venue.genres, work: venue.work, workTitle: "The room", stats: stats) {
            if isMine {
                if let onEdit {
                    OwnProfileButtons(editTitle: "Edit venue", listed: venue.published,
                                      listedText: ("Visible to artists", "Hidden from artists"),
                                      onEdit: onEdit, onCompose: { composing = true })
                }
            } else if venue.isUnclaimed {
                UnclaimedVenueNote()
            } else {
                FollowButtons(stats: stats, target: venue.identity)
                if session.role == .artist {
                    Button {
                        pitching = true
                    } label: {
                        Label("Ask to play here", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                }
            }
        } about: {
            about
        }
        .onNewPost { composing = true }
        .navigationTitle(venue.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isMine {
                SaveProfileButton(identity: venue.identity)
                if !venue.isFromList { ReportBlockMenu(target: venue.id, kind: "venue", name: venue.name) }
            }
        }
        // Once, not again each time you come back from a post or event (that reload redrew the
        // grid under you and could jump the page). Pull down to refresh.
        .task { if !stats.loaded { await stats.load(blocked: session.blocked) } }
        .refreshable { await stats.load(blocked: session.blocked) }
        .navigationDestination(item: $stats.showing) { mode in
            FollowList(uid: venue.id, mode: mode)
        }
        .navigationDestination(isPresented: $stats.messaging) {
            ChatOpener(target: venue.identity)
        }
        .sheet(isPresented: $pitching) {
            NavigationStack { PitchForm(venue: venue) }
        }
        .sheet(isPresented: $composing) {
            NavigationStack {
                ComposeView { posted in
                    stats.added(posted)
                    stats.tab = .posts
                }
            }
        }
    }

    @ViewBuilder private var about: some View {
        if let place = PostPlace(venue: venue) {
            AboutSection("Where") {
                PlaceMapCard(place: place)
            }
        } else if !venue.address.isEmpty {
            AboutSection("Where") { Text(venue.address) }
        }
        let details: [(String, String)] = [
            ("Stage", venue.stage), ("Sound system", venue.soundSystem), ("Backline", venue.backline),
            ("Music nights", venue.hours), ("Typical pay", venue.typicalPay),
        ].filter { !$0.1.isEmpty }
        if !details.isEmpty {
            AboutSection("Details") {
                ForEach(details.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(details[i].0).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                        Text(details[i].1)
                    }
                }
            }
        }
        AboutSection("Contact") {
            if !venue.contactName.isEmpty { LabeledContent("Booking", value: venue.contactName) }
            LinkRow(title: venue.phone, icon: "phone", url: GigPlan.phoneURL(venue.phone))
            LinkRow(title: venue.email, icon: "envelope", url: GigPlan.emailURL(venue.email))
            LinkRow(title: "Website", icon: "globe", url: Links.url(venue.website))
            LinkRow(title: "Instagram", icon: "camera", url: Links.instagram(venue.instagram))
        }
    }
}

/// "I'm a": every role an artist does (Producer and DJ...), up to ArtistProfile.maxRoles.
/// The first one picked is their main role.
struct RolePicker: View {
    @Binding var roles: [ArtistKind]

    var body: some View {
        NavigationLink {
            RoleList(roles: $roles)
        } label: {
            LabeledContent("I'm a", value: roles.map(\.label).joined(separator: ", "))
        }
    }
}

private struct RoleList: View {
    @Binding var roles: [ArtistKind]

    var body: some View {
        List {
            Section {
                ForEach(ArtistKind.performers, id: \.self) { row($0) }
            } header: {
                Text("Performers")
            } footer: {
                Text("Pick everything you do, up to \(ArtistProfile.maxRoles). The first one you picked shows first on your profile.")
            }
            Section("Crew and staff") {
                ForEach(ArtistKind.crew, id: \.self) { row($0) }
            }
            Section {
                row(.other)
            }
        }
        .navigationTitle("What you do")
    }

    private func row(_ k: ArtistKind) -> some View {
        Button {
            if let i = roles.firstIndex(of: k) {
                // Keep at least one role.
                if roles.count > 1 { roles.remove(at: i) }
            } else if roles.count < ArtistProfile.maxRoles {
                roles.append(k)
            }
        } label: {
            HStack {
                Text(k.label).foregroundStyle(.primary)
                Spacer()
                if let i = roles.firstIndex(of: k) {
                    if i == 0 && roles.count > 1 {
                        Text("Main").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                    }
                    Image(systemName: "checkmark").foregroundStyle(Color.brand)
                }
            }
        }
        .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
    }
}
