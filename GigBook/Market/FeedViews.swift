import FirebaseFirestore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: The feed (Home tab)

struct FeedView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @EnvironmentObject private var connect: ConnectModel
    @State private var scope: FeedScope = .everyone
    @State private var posts: [Post] = []
    @State private var loadedScope: FeedScope?
    @State private var loading = false
    @State private var error: String?
    @State private var pickedDefault = false

    private var role: Role { session.role ?? .artist }
    /// Fans read and like posts; they don't post, follow or message (no public profile).
    private var isFan: Bool { role == .fan }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Fans see everyone's posts: they don't follow, and gig openings are for artists and venues.
                    if isFan {
                        Color.clear.frame(height: 8)
                    } else {
                        PillPicker(selection: $scope, options: FeedScope.allCases) { $0.label(for: role) }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                    if social.me == nil && !loading && !isFan {
                        profileNudge
                    }
                    if posts.isEmpty && !loading {
                        emptyState.padding(.top, 40)
                    }
                    ForEach(posts) { p in
                        PostCard(post: p) { posts.removeAll { $0.id == p.id } }
                        Divider()
                    }
                }
            }
            .background(Afterglow())
            .overlay { if loading && posts.isEmpty { ProgressView() } }
            .refreshable { await load() }
            // Once per scope, not again every time you come back from a post or profile (that
            // reload jumped the feed back to the top). Pull down to refresh.
            .task(id: scope) { if loadedScope != scope { await load() } }
            .onChange(of: social.following) { old, new in
                // Open on Following once there's someone to follow; reload it when that changes.
                if !pickedDefault && old.isEmpty && !new.isEmpty {
                    pickedDefault = true
                    scope = .following
                } else if scope == .following {
                    Task { await load() }
                }
            }
            .homeLogoTitle()
            .appRoutes()
            // Activity on the left; finding artists and venues (what the Discover tab was) on the
            // right. Posting is on your own profile; messages are their own tab.
            .toolbar {
                if !isFan {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            ActivityView()
                        } label: {
                            BadgedIcon(systemImage: "bell", count: connect.newActivity(blocked: session.blocked))
                        }
                        .accessibilityLabel("Activity")
                    }
                }
                // Everyone has a Discover tab now, so there's no separate search button here.
            }
            .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private var profileNudge: some View {
        Label(role == .artist
              ? "Set up your artist profile in the Profile tab to post, comment and follow."
              : role == .label
              ? "Set up your label's page in the Profile tab to post, follow artists and book them."
              : "Set up your venue profile in the Profile tab to post gig openings and follow artists.",
              systemImage: "person.crop.circle.badge.plus")
            .font(.ui(.subheadline))
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
    }

    /// An empty feed gets the orbit drawing with a pink glow at its center (v2 design boards,
    /// board 4) instead of a grey icon and a paragraph.
    @ViewBuilder private var emptyState: some View {
        switch scope {
        case .following:
            quiet("Your feed is quiet",
                  role == .artist
                    ? "Follow venues you'd like to play, labels you'd like to sign with and artists you rate. Their posts and gig openings show up here."
                    : "Follow artists you like. Their new clips and open dates show up here.") {
                Button("See everyone") { scope = .everyone }.buttonStyle(.brandOutline)
            }
        case .everyone:
            quiet("No posts yet", error ?? (isFan ? "Artists and venues post their shows and clips here. Tap the magnifying glass to find some."
                                                 : "Be the first: tap New post on your profile.")) { EmptyView() }
        case .gigs:
            let title: String = role == .artist ? "No gig openings right now" : "No open dates right now"
            let detail: String = role == .artist
                ? "Venues post here when they need an act. You can also pitch any venue from Discover."
                : role == .label
                ? "Artists post the dates they're free. Tap one to book them for your night."
                : "Artists post the dates they're free. Post a gig opening and artists can tell you they're interested."
            quiet(title, detail) { EmptyView() }
        }
    }

    private func quiet<A: View>(_ title: String, _ detail: String, @ViewBuilder action: () -> A) -> some View {
        VStack(spacing: 14) {
            OrbitArt().frame(width: 200, height: 200)
            Text(title).font(.display(22, .heavy, relativeTo: .title2)).multilineTextAlignment(.center)
            Text(detail).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary).multilineTextAlignment(.center)
            action().padding(.top, 4)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            var list = try await Social.feed(scope, role: role, following: Array(social.following))
            list = Feed.visible(list, blocked: session.blocked)
            if scope == .gigs { list = Feed.gigsFirst(list, city: social.me?.city ?? "") }
            posts = list
            loadedScope = scope
            error = nil
            await social.loadLikes(for: list)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: One post

struct PostCard: View {
    enum Style { case feed, detail, compact }

    let post: Post
    var style: Style = .feed
    /// Called when the post should leave the list (deleted, or its author blocked).
    var onGone: () -> Void = {}

    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var delta = 0
    @State private var confirmDelete = false
    @State private var reporting = false
    @State private var reason = ""
    @State private var notice: String?
    @State private var pitchVenue: VenueProfile?
    @State private var bookArtist: ArtistProfile?
    @State private var opening = false

    private var mine: Bool { post.authorId == session.uid }
    private var liked: Bool { social.liked.contains(post.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if post.isDated { gigBox }
            let media = post.mediaItems
            if !media.isEmpty {
                PostMediaView(items: media, height: style == .compact ? 140 : 340)
            }
            if !post.text.isEmpty {
                Text(post.text)
                    .lineLimit(style == .compact ? 3 : nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !post.tagList.isEmpty {
                TagLine(tags: post.tagList, linked: style != .compact)
            }
            if let link = Links.url(post.link), style != .compact {
                LinkCard(url: link)
            }
            if style == .detail, let place = post.place {
                PlaceMapCard(place: place)
            }
            if style == .compact {
                Label("\(post.likeCount)   \(post.commentCount) comments", systemImage: "heart")
                    .font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            } else {
                actions
            }
        }
        .padding(style == .compact ? 0 : 16)
        .padding(.vertical, style == .compact ? 4 : 0)
        .onChange(of: post.likeCount) { _, _ in delta = 0 }
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete post", role: .destructive) {
                Task {
                    do {
                        try await Social.delete(post)
                        onGone()
                    } catch {
                        notice = error.localizedDescription
                    }
                }
            }
        }
        .alert("Report this post", isPresented: $reporting) {
            TextField("What's wrong?", text: $reason)
            Button("Send report") {
                Task {
                    if let uid = session.uid { try? await Market.report(post.authorId, kind: "post:\(post.id)", reason: reason, by: uid) }
                    reason = ""
                    notice = "Thanks. The report is reviewed within 24 hours."
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Artist Sphere", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
        .sheet(item: $pitchVenue) { v in
            NavigationStack { PitchForm(venue: v, opening: post) }
        }
        .sheet(item: $bookArtist) { a in
            NavigationStack { BookingRequestForm(artist: a, service: a.services.first, date: post.gigDate) }
        }
    }

    private var subtitle: String {
        var parts = [post.authorRole.label]
        if !post.authorCity.isEmpty { parts.append(post.authorCity) }
        parts.append(post.createdAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var header: some View {
        let byline = VStack(alignment: .leading, spacing: 1) {
            Text(post.authorName).font(.ui(.subheadline).bold()).foregroundStyle(.primary)
            Text(subtitle).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
        }
        HStack(spacing: 10) {
            if style == .compact {
                Avatar(url: post.authorPhotoURL, name: post.authorName, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    byline
                    if let place = post.place { PlaceLine(place: place, tappable: false) }
                }
            } else {
                NavigationLink {
                    ProfileScreen(uid: post.authorId, role: post.authorRole)
                } label: {
                    Avatar(url: post.authorPhotoURL, name: post.authorName, size: 40)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 1) {
                    NavigationLink {
                        ProfileScreen(uid: post.authorId, role: post.authorRole)
                    } label: {
                        byline
                    }
                    .buttonStyle(.plain)
                    // Like Instagram, the location sits under the name; tap it for the map.
                    if let place = post.place { PlaceLine(place: place) }
                }
            }
            Spacer()
            if style != .compact { menu }
        }
    }

    private var menu: some View {
        Menu {
            if mine {
                Button("Delete post", systemImage: "trash", role: .destructive) { confirmDelete = true }
            } else {
                if let me = session.uid, post.isTagged(me) {
                    Button("Remove me from this post", systemImage: "person.crop.square.badge.minus") {
                        Task {
                            do {
                                try await Social.untag(post.id, uid: me)
                                notice = "You're no longer tagged in this post. It won't show on your profile."
                            } catch {
                                notice = "Couldn't remove the tag: \(error.localizedDescription)"
                            }
                        }
                    }
                }
                Button("Report post", systemImage: "flag") { reporting = true }
                Button("Block \(post.authorName)", systemImage: "hand.raised", role: .destructive) {
                    Task {
                        try? await session.block(post.authorId)
                        onGone()
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis").padding(8).foregroundStyle(Color.textSecondary)
        }
    }

    /// A gig opening or open date as a ticket stub (v2 design boards, board 4): the date in big
    /// Unbounded numbers on the stub, the details in mono.
    @ViewBuilder private var gigBox: some View {
        let details = [
            post.pay > 0 ? (post.kind == .opening ? "Pays \(money(post.pay))" : "Asks \(money(post.pay))") : "",
            post.setMinutes > 0 ? GigPlan.setLength(post.setMinutes) : "",
        ].filter { !$0.isEmpty }
        let body = VStack(alignment: .leading, spacing: 5) {
            Label(post.kind.label.uppercased(), systemImage: post.kind.icon)
                .font(.mono(11, .semibold, relativeTo: .caption))
                .tracking(1)
                .foregroundStyle(Color.brandSecondary)
            Text(post.authorName).font(.display(17, .heavy, relativeTo: .headline)).lineLimit(2)
            if let d = post.gigDate, post.kind == .opening {
                Text(d.formatted(date: .omitted, time: .shortened)).font(.mono(14, .semibold, relativeTo: .subheadline))
            }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.mono(14, .semibold, relativeTo: .subheadline))
            }
            if !post.genres.isEmpty { GenreTags(genres: post.genres) }
        }
        if let d = post.gigDate {
            TicketStub(date: d, lit: post.isCurrent()) { body }
        } else {
            body
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .plainCard(cornerRadius: 18)
        }
    }

    private var actions: some View {
        HStack(spacing: 22) {
            Button {
                Task { await like() }
            } label: {
                Label("\(max(0, post.likeCount + delta))", systemImage: liked ? "heart.fill" : "heart")
                    .foregroundStyle(liked ? Color.neonMagenta : Color.textSecondary)
            }
            if style == .feed {
                NavigationLink {
                    PostDetail(post: post)
                } label: {
                    Label("\(post.commentCount)", systemImage: "bubble.right").foregroundStyle(Color.textSecondary)
                }
            } else {
                Label("\(post.commentCount)", systemImage: "bubble.right").foregroundStyle(Color.textSecondary)
            }
            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up").foregroundStyle(Color.textSecondary)
            }
            Spacer()
            callToAction
        }
        .font(.ui(.subheadline))
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
    }

    /// The next step for a gig post: an artist answers an opening, a venue books an open date.
    @ViewBuilder private var callToAction: some View {
        if !mine && post.isCurrent() {
            if post.kind == .opening && session.role == .artist {
                Button {
                    Task { await loadThenAct() }
                } label: {
                    if opening { ProgressView() } else { Text("I'm interested") }
                }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
                .controlSize(.small)
            } else if post.kind == .available && (session.role?.books ?? false) {
                Button {
                    Task { await loadThenAct() }
                } label: {
                    if opening { ProgressView() } else { Text("Book") }
                }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
                .controlSize(.small)
            }
        }
    }

    private var shareText: String {
        var s = "\(post.authorName) on Artist Sphere"
        if let d = post.gigDate { s += " · \(post.kind.label): \(d.formatted(date: .abbreviated, time: .omitted))" }
        if let place = post.place { s += "\n📍 \(place.label)" }
        if !post.text.isEmpty { s += "\n\n\(post.text)" }
        if !post.tagList.isEmpty { s += "\nWith " + post.tagList.map(\.name).joined(separator: ", ") }
        if !post.link.isEmpty { s += "\n\(post.link)" }
        if let place = post.place, let maps = place.mapsURL { s += "\n\(maps.absoluteString)" }
        return s
    }

    private func like() async {
        let was = liked
        do {
            let now = try await social.toggleLike(post)
            if now != was { delta += now ? 1 : -1 }
        } catch {
            notice = "Couldn't save the like: \(error.localizedDescription)"
        }
    }

    private func loadThenAct() async {
        opening = true
        defer { opening = false }
        if post.kind == .opening {
            pitchVenue = try? await Market.venue(post.authorId)
            if pitchVenue == nil { notice = "This venue isn't on Artist Sphere anymore." }
        } else {
            bookArtist = try? await Market.artist(post.authorId)
            if bookArtist == nil { notice = "This artist's profile is hidden right now." }
        }
    }
}

/// A tappable preview of a link: the site's icon and address.
struct LinkCard: View {
    let url: URL

    private var site: (name: String, icon: String) {
        let host = (url.host ?? "").lowercased()
        if host.contains("soundcloud") { return ("SoundCloud", "waveform") }
        if host.contains("youtube") || host.contains("youtu.be") { return ("YouTube", "play.rectangle.fill") }
        if host.contains("spotify") { return ("Spotify", "music.note") }
        if host.contains("instagram") { return ("Instagram", "camera") }
        if host.contains("tiktok") { return ("TikTok", "play.circle") }
        if host.contains("mixcloud") { return ("Mixcloud", "waveform") }
        if host.contains("bandcamp") { return ("Bandcamp", "music.note.list") }
        return (host.replacingOccurrences(of: "www.", with: ""), "link")
    }

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                Image(systemName: site.icon)
                    .font(.ui(.title3))
                    .frame(width: 40, height: 40)
                    .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(site.name).font(.ui(.subheadline).bold()).foregroundStyle(.primary)
                    Text(url.absoluteString).font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            }
            .padding(10)
            .background(Color.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// Loads someone's profile by ID, for links from posts, comments and follower lists.
struct ProfileScreen: View {
    let uid: String
    let role: Role
    @State private var artist: ArtistProfile?
    @State private var venue: VenueProfile?
    @State private var label: LabelProfile?
    @State private var loaded = false

    var body: some View {
        Group {
            if let artist {
                ArtistProfileView(artist: artist)
            } else if let venue {
                VenueProfileView(venue: venue)
            } else if let label {
                LabelProfileView(label: label)
            } else if loaded {
                ContentUnavailableView("Profile not available", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("It may be hidden or deleted."))
            } else {
                ProgressView()
            }
        }
        .task {
            // A place from the map's venue list (saved from its page): rebuilt from the list on the phone.
            if uid.hasPrefix(VenueProfile.listPrefix) {
                let id = String(uid.dropFirst(VenueProfile.listPrefix.count))
                if let p = await NearbyPlace.all().first(where: { $0.id == id }) { venue = VenueProfile(place: p) }
                loaded = true
                return
            }
            switch role {
            case .artist: artist = try? await Market.artist(uid)
            case .label: label = try? await Market.label(uid)
            default: venue = try? await Market.venue(uid)
            }
            loaded = true
        }
    }
}

// MARK: A post and its comments

struct PostDetail: View {
    let post: Post
    /// Called when the post is deleted (or its author blocked), before going back.
    var onGone: () -> Void = {}
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @Environment(\.dismiss) private var dismiss
    @State private var comments: [Comment] = []
    @State private var listener: ListenerRegistration?
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    private var me: String { session.uid ?? "" }

    var body: some View {
        let shown = comments.filter { !session.blocked.contains($0.from) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PostCard(post: post, style: .detail) {
                    onGone()
                    dismiss()
                }
                Divider()
                if shown.isEmpty {
                    Text("No comments yet.").foregroundStyle(Color.textSecondary).padding()
                }
                ForEach(shown) { c in
                    CommentRow(comment: c, canDelete: c.from == me || post.authorId == me) {
                        Task {
                            do { try await Social.deleteComment(c, on: post.id) } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Fans read comments; commenting needs a profile, so people know who's talking.
            if session.role?.hasProfile ?? false {
                HStack(alignment: .bottom) {
                    TextField("Add a comment", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await send() }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.ui(.title2))
                    }
                    .disabled(draft.trimmed.isEmpty || sending)
                }
                .padding()
                .background(.bar)
            }
        }
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            listener = Social.listenComments(post: post.id) { comments = $0 }
        }
        .onDisappear {
            listener?.remove()
            listener = nil
        }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func send() async {
        guard let role = session.role else { return }
        let text = draft
        sending = true
        defer { sending = false }
        do {
            try await Social.comment(text, on: post, uid: me, role: role)
            draft = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CommentRow: View {
    let comment: Comment
    let canDelete: Bool
    var onDelete: () -> Void
    @EnvironmentObject private var session: Session
    @State private var reporting = false
    @State private var reason = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NavigationLink {
                ProfileScreen(uid: comment.from, role: comment.fromRole)
            } label: {
                Avatar(url: comment.fromPhotoURL, name: comment.fromName, size: 32)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(comment.fromName).font(.ui(.subheadline).bold())
                    Text(comment.at.formatted(.relative(presentation: .named))).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
                }
                Text(comment.text).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Menu {
                if canDelete {
                    Button("Delete comment", systemImage: "trash", role: .destructive, action: onDelete)
                }
                if comment.from != session.uid {
                    Button("Report comment", systemImage: "flag") { reporting = true }
                    Button("Block \(comment.fromName)", systemImage: "hand.raised", role: .destructive) {
                        Task { try? await session.block(comment.from) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").padding(6).foregroundStyle(Color.textSecondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .alert("Report this comment", isPresented: $reporting) {
            TextField("What's wrong?", text: $reason)
            Button("Send report") {
                Task {
                    if let uid = session.uid {
                        try? await Market.report(comment.from, kind: "comment:\(comment.id)", reason: reason, by: uid)
                    }
                    reason = ""
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: Writing a post

struct ComposeView: View {
    var onPosted: (Post) -> Void
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Post()
    @State private var date = GigsView.nextShowTime()
    @State private var picks: [PhotosPickerItem] = []
    @State private var media: [DraftMedia] = []
    @State private var loadingMedia = false
    @State private var pickingPlace = false
    /// Places offered with one tap: your own venue, and venues you've tagged.
    @State private var suggestedPlaces: [PostPlace] = []
    @State private var posting = false
    @State private var status: String?
    @State private var progress: Double?
    @State private var error: String?

    private var role: Role { session.role ?? .artist }

    private var tags: Binding<[PostTag]> {
        Binding(get: { draft.tags ?? [] }, set: { draft.tags = $0.isEmpty ? nil : $0 })
    }
    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    private var prompt: String {
        switch draft.kind {
        case .update: return role == .artist ? "New mix, a clip, how last night went..." : role == .label ? "A new release, a signing, your next label night..." : "What's on, what the room's like, who killed it last weekend..."
        case .opening: return "What you're looking for: the night, the crowd, the sound."
        case .available: return "Where you'll be, what kind of set, anything a venue should know."
        }
    }

    private var help: String {
        switch draft.kind {
        case .update: return "Shows on your profile and in your followers' feeds."
        case .opening: return "Artists see this under Gig openings and can tap I'm interested to send you a request."
        case .available: return "Venues and labels see this under Open dates and can tap Book to send you a request."
        }
    }

    var body: some View {
        Form { Group {
            if let status {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(status).font(.ui(.subheadline))
                        if let progress { ProgressView(value: progress) } else { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
            }
            Section {
                // Labels only post updates, so they get no choice to make.
                if PostKind.allowed(for: role).count > 1 {
                    Picker("Kind", selection: $draft.kind) {
                        ForEach(PostKind.allowed(for: role), id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                TextField(prompt, text: $draft.text, axis: .vertical)
                    .lineLimit(4...10)
            } footer: {
                Text(help)
            }
            if Market.photosEnabled {
                mediaSection
            }
            peopleAndPlaceSection
            if draft.isDated {
                Section(draft.kind == .opening ? "The gig" : "The date") {
                    if draft.kind == .opening {
                        DatePicker("Set starts", selection: $date, in: Date()...)
                        Stepper(value: $draft.setMinutes, in: 0...720, step: 15) {
                            LabeledContent("Set length", value: draft.setMinutes == 0 ? "Not set" : GigPlan.setLength(draft.setMinutes))
                        }
                    } else {
                        DatePicker("Free on", selection: $date, in: Date()..., displayedComponents: .date)
                    }
                    LabeledContent(draft.kind == .opening ? "Pays" : "Asking") {
                        TextField("Ask", value: $draft.pay, format: .currency(code: currency))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    GenrePicker(genres: $draft.genres)
                }
            }
            Section {
                TextField("Link to a mix, clip or event (optional)", text: $draft.link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            }
            .listRowBackground(Color.surface).listRowSeparatorTint(Color.border)
        }
        .disabled(posting)
        .navigationTitle("New post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() }.disabled(posting) }
            ToolbarItem(placement: .confirmationAction) {
                if posting { ProgressView() } else { Button("Post") { Task { await post() } }.disabled(loadingMedia) }
            }
        }
        // Swiping the sheet away would lose the picked photos and videos without cleaning up.
        .interactiveDismissDisabled(posting || !media.isEmpty)
        .onChange(of: picks) { _, picked in
            guard !picked.isEmpty else { return }
            picks = []
            Task { await add(picked) }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(prompt: "Add a location") { draft.place = PostPlace($0) }
        }
        .task { await loadMyPlace() }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var mediaSection: some View {
        Section {
            if !media.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(media) { m in draftThumb(m) }
                    }
                    .padding(.vertical, 4)
                }
            }
            if loadingMedia {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Adding…").foregroundStyle(Color.textSecondary)
                }
            } else if media.count < Post.maxMedia {
                PhotosPicker(selection: $picks, maxSelectionCount: Post.maxMedia - media.count,
                             matching: .any(of: [.images, .videos])) {
                    Label(media.isEmpty ? "Add photos or videos" : "Add more", systemImage: "photo.on.rectangle.angled")
                }
            }
        } footer: {
            Text("Up to \(Post.maxMedia). Swipe through them on the post. Videos can be up to \(Portfolio.maxVideoSeconds) seconds and are shrunk to 720p.")
        }
    }

    private func draftThumb(_ m: DraftMedia) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let img = m.thumb {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Color.brand.opacity(0.15)
                }
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottomLeading) {
                if m.isVideo {
                    Label(Portfolio.durationLabel(m.seconds), systemImage: "play.fill")
                        .font(.ui(.caption2).bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(4)
                }
            }
            Button {
                m.discard()
                media.removeAll { $0.id == m.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.ui(.title3))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.borderless)
            .padding(2)
            .accessibilityLabel(m.isVideo ? "Remove video" : "Remove photo")
        }
    }

    private var peopleAndPlaceSection: some View {
        Section {
            NavigationLink {
                TagPicker(tags: tags) { v in
                    if let p = PostPlace(venue: v), !suggestedPlaces.contains(p) { suggestedPlaces.append(p) }
                }
            } label: {
                LabeledContent {
                    Text(draft.tagList.isEmpty ? "" : draft.tagList.map(\.name).joined(separator: ", ")).lineLimit(1)
                } label: {
                    Label("Tag people", systemImage: "person.crop.square")
                }
            }
            if let place = draft.place {
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.name)
                            if !place.address.isEmpty { Text(place.address).font(.ui(.caption)).foregroundStyle(Color.textSecondary).lineLimit(1) }
                        }
                    } icon: {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Color.brand)
                    }
                    Spacer()
                    Button {
                        draft.place = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.textSecondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove location")
                }
            } else {
                Button {
                    pickingPlace = true
                } label: {
                    Label("Add location", systemImage: "mappin.and.ellipse")
                }
                ForEach(suggestedPlaces, id: \.self) { p in
                    Button {
                        draft.place = p
                    } label: {
                        Label("At \(p.name)", systemImage: "mappin")
                    }
                }
            }
        } footer: {
            Text("Tagged artists and venues are told, and the post shows on their profile under Tagged. You pick the location on Apple Maps; Artist Sphere never reads your phone's location.")
        }
    }

    /// A venue can put its own address on a post in one tap.
    private func loadMyPlace() async {
        guard role == .venue, let uid = session.uid, suggestedPlaces.isEmpty,
              let v = try? await Market.venue(uid), let p = PostPlace(venue: v) else { return }
        suggestedPlaces.insert(p, at: 0)
    }

    /// Loads picked photos and videos into the draft. Videos over a minute are turned away here,
    /// before anything uploads.
    private func add(_ picked: [PhotosPickerItem]) async {
        loadingMedia = true
        defer { loadingMedia = false }
        var problems: [String] = []
        for pick in picked {
            guard media.count < Post.maxMedia else { break }
            let isVideo = pick.supportedContentTypes.contains { $0.conforms(to: .movie) }
            do {
                if isVideo {
                    guard let movie = try await pick.loadTransferable(type: PickedMovie.self) else { continue }
                    let seconds = try await Market.videoSeconds(movie.url)
                    if let problem = Portfolio.videoProblem(seconds: seconds) {
                        try? FileManager.default.removeItem(at: movie.url)
                        problems.append(problem)
                        continue
                    }
                    let still = await Market.videoStill(movie.url)
                    media.append(DraftMedia(source: .video(movie.url), thumb: still, seconds: Int(seconds.rounded())))
                } else {
                    guard let data = try await pick.loadTransferable(type: Data.self) else { continue }
                    guard let img = UIImage(data: data) else {
                        problems.append("One of those isn't a photo Artist Sphere can read.")
                        continue
                    }
                    let thumb = await img.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240))
                    media.append(DraftMedia(source: .photo(data), thumb: thumb ?? img))
                }
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty { error = problems.joined(separator: "\n\n") }
    }

    private func cancel() {
        media.forEach { $0.discard() }
        dismiss()
    }

    private func post() async {
        guard let uid = session.uid else { return }
        var p = draft
        p.authorRole = role
        p.gigDate = p.isDated ? date : nil
        let problems = p.problems(hasPhoto: !media.isEmpty)
        if !problems.isEmpty {
            error = problems.joined(separator: "\n")
            return
        }
        posting = true
        defer {
            posting = false
            status = nil
            progress = nil
        }
        do {
            let posted = try await Social.publish(p, media: media, uid: uid, role: role) { line, fraction in
                status = line
                progress = fraction
            }
            media.forEach { $0.discard() }
            media = []
            onPosted(posted)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
