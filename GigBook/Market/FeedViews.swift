import FirebaseFirestore
import PhotosUI
import SwiftUI
import UIKit

// MARK: The feed (Home tab)

struct FeedView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @EnvironmentObject private var connect: ConnectModel
    @State private var scope: FeedScope = .everyone
    @State private var posts: [Post] = []
    @State private var loading = false
    @State private var error: String?
    @State private var composing = false
    @State private var pickedDefault = false

    private var role: Role { session.role ?? .artist }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Picker("Show", selection: $scope) {
                        ForEach(FeedScope.allCases, id: \.self) { Text($0.label(for: role)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    if social.me == nil && !loading {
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
            .overlay { if loading && posts.isEmpty { ProgressView() } }
            .refreshable { await load() }
            .task(id: scope) { await load() }
            .onChange(of: social.following) { old, new in
                // Open on Following once there's someone to follow; reload it when that changes.
                if !pickedDefault && old.isEmpty && !new.isEmpty {
                    pickedDefault = true
                    scope = .following
                } else if scope == .following {
                    Task { await load() }
                }
            }
            .navigationTitle("Giga")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    NavigationLink {
                        ActivityView()
                    } label: {
                        BadgedIcon(systemImage: "bell", count: connect.newActivity(blocked: session.blocked))
                    }
                    .accessibilityLabel("Activity")
                    NavigationLink {
                        InboxView()
                    } label: {
                        BadgedIcon(systemImage: "paperplane", count: connect.unreadChats(blocked: session.blocked))
                    }
                    .accessibilityLabel("Messages")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if social.me == nil { error = Social.needsProfile.message } else { composing = true }
                    } label: {
                        Label("New post", systemImage: "square.and.pencil")
                    }
                }
            }
            .sheet(isPresented: $composing) {
                NavigationStack {
                    ComposeView { posted in
                        if scope != .gigs || posted.kind == FeedScope.gigKind(for: role) { posts.insert(posted, at: 0) }
                    }
                }
            }
            .alert("Giga", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private var profileNudge: some View {
        Label(role == .artist
              ? "Set up your artist profile in the Profile tab to post, comment and follow."
              : "Set up your venue profile in the Profile tab to post gig openings and follow artists.",
              systemImage: "person.crop.circle.badge.plus")
            .font(.subheadline)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
    }

    @ViewBuilder private var emptyState: some View {
        switch scope {
        case .following:
            ContentUnavailableView {
                Label("Nobody followed yet", systemImage: "person.2")
            } description: {
                Text(role == .artist
                     ? "Follow venues you'd like to play and artists you rate. Their posts and gig openings show up here."
                     : "Follow artists you like. Their new clips and open dates show up here.")
            } actions: {
                Button("See everyone") { scope = .everyone }
            }
        case .everyone:
            ContentUnavailableView("No posts yet", systemImage: "text.bubble",
                                   description: Text(error ?? "Be the first: tap the pencil to post."))
        case .gigs:
            let title: String = role == .artist ? "No gig openings right now" : "No open dates right now"
            let detail: String = role == .artist
                ? "Venues post here when they need an act. You can also pitch any venue from Discover."
                : "Artists post the dates they're free. Post a gig opening and artists can tell you they're interested."
            ContentUnavailableView(title, systemImage: "megaphone", description: Text(detail))
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            var list = try await Social.feed(scope, role: role, following: Array(social.following))
            list = Feed.visible(list, blocked: session.blocked)
            if scope == .gigs { list = Feed.gigsFirst(list, city: social.me?.city ?? "") }
            posts = list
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
            if !post.text.isEmpty {
                Text(post.text)
                    .lineLimit(style == .compact ? 3 : nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let u = URL(string: post.photoURL), !post.photoURL.isEmpty {
                AsyncImage(url: u) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Color.purple.opacity(0.08)
                }
                .frame(maxWidth: .infinity)
                .frame(height: style == .compact ? 140 : 280)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if let link = Links.url(post.link), style != .compact {
                LinkCard(url: link)
            }
            if style == .compact {
                Label("\(post.likeCount)   \(post.commentCount) comments", systemImage: "heart")
                    .font(.caption).foregroundStyle(.secondary)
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
        .alert("Giga", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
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
        let label = HStack(spacing: 10) {
            Avatar(url: post.authorPhotoURL, name: post.authorName, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(post.authorName).font(.subheadline.bold()).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        HStack {
            if style == .compact {
                label
            } else {
                NavigationLink {
                    ProfileScreen(uid: post.authorId, role: post.authorRole)
                } label: {
                    label
                }
                .buttonStyle(.plain)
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
                Button("Report post", systemImage: "flag") { reporting = true }
                Button("Block \(post.authorName)", systemImage: "hand.raised", role: .destructive) {
                    Task {
                        try? await session.block(post.authorId)
                        onGone()
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis").padding(8).foregroundStyle(.secondary)
        }
    }

    private var gigBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(post.kind.label.uppercased(), systemImage: post.kind.icon)
                .font(.caption.bold())
                .foregroundStyle(.purple)
            if let d = post.gigDate {
                Text(post.kind == .opening ? d.formatted(date: .complete, time: .shortened) : d.formatted(date: .complete, time: .omitted))
                    .font(.headline)
            }
            let details = [
                post.pay > 0 ? (post.kind == .opening ? "Pays \(money(post.pay))" : "Asks \(money(post.pay))") : "",
                post.setMinutes > 0 ? GigPlan.setLength(post.setMinutes) : "",
            ].filter { !$0.isEmpty }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.subheadline)
            }
            if !post.genres.isEmpty { GenreTags(genres: post.genres) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var actions: some View {
        HStack(spacing: 22) {
            Button {
                Task { await like() }
            } label: {
                Label("\(max(0, post.likeCount + delta))", systemImage: liked ? "heart.fill" : "heart")
                    .foregroundStyle(liked ? Color.pink : Color.secondary)
            }
            if style == .feed {
                NavigationLink {
                    PostDetail(post: post)
                } label: {
                    Label("\(post.commentCount)", systemImage: "bubble.right").foregroundStyle(.secondary)
                }
            } else {
                Label("\(post.commentCount)", systemImage: "bubble.right").foregroundStyle(.secondary)
            }
            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up").foregroundStyle(.secondary)
            }
            Spacer()
            callToAction
        }
        .font(.subheadline)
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
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if post.kind == .available && session.role == .venue {
                Button {
                    Task { await loadThenAct() }
                } label: {
                    if opening { ProgressView() } else { Text("Book") }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private var shareText: String {
        var s = "\(post.authorName) on Giga"
        if let d = post.gigDate { s += " · \(post.kind.label): \(d.formatted(date: .abbreviated, time: .omitted))" }
        if !post.text.isEmpty { s += "\n\n\(post.text)" }
        if !post.link.isEmpty { s += "\n\(post.link)" }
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
            if pitchVenue == nil { notice = "This venue isn't on Giga anymore." }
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
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .background(.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(site.name).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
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
    @State private var loaded = false

    var body: some View {
        Group {
            if let artist {
                ArtistProfileView(artist: artist)
            } else if let venue {
                VenueProfileView(venue: venue)
            } else if loaded {
                ContentUnavailableView("Profile not available", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("It may be hidden or deleted."))
            } else {
                ProgressView()
            }
        }
        .task {
            if role == .artist { artist = try? await Market.artist(uid) } else { venue = try? await Market.venue(uid) }
            loaded = true
        }
    }
}

// MARK: A post and its comments

struct PostDetail: View {
    let post: Post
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
                PostCard(post: post, style: .detail) { dismiss() }
                Divider()
                if shown.isEmpty {
                    Text("No comments yet.").foregroundStyle(.secondary).padding()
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
            HStack(alignment: .bottom) {
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(draft.trimmed.isEmpty || sending)
            }
            .padding()
            .background(.bar)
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
        .alert("Giga", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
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
                    Text(comment.fromName).font(.subheadline.bold())
                    Text(comment.at.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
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
                Image(systemName: "ellipsis").padding(6).foregroundStyle(.secondary)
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
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: Data?
    @State private var posting = false
    @State private var error: String?

    private var role: Role { session.role ?? .artist }
    private var currency: String { Locale.current.currency?.identifier ?? "USD" }

    private var prompt: String {
        switch draft.kind {
        case .update: return role == .artist ? "New mix, a clip, how last night went..." : "What's on, what the room's like, who killed it last weekend..."
        case .opening: return "What you're looking for: the night, the crowd, the sound."
        case .available: return "Where you'll be, what kind of set, anything a venue should know."
        }
    }

    private var help: String {
        switch draft.kind {
        case .update: return "Shows on your profile and in your followers' feeds."
        case .opening: return "Artists see this under Gig openings and can tap I'm interested to send you a request."
        case .available: return "Venues see this under Open dates and can tap Book to send you a request."
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $draft.kind) {
                    ForEach(PostKind.allowed(for: role), id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField(prompt, text: $draft.text, axis: .vertical)
                    .lineLimit(4...10)
            } footer: {
                Text(help)
            }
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
                if Market.photosEnabled {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photo == nil ? "Add a photo" : "Change photo", systemImage: "photo")
                    }
                    if let photo, let img = UIImage(data: photo) {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 220)
                    }
                }
            }
        }
        .navigationTitle("New post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if posting { ProgressView() } else { Button("Post") { Task { await post() } } }
            }
        }
        .onChange(of: photoItem) { _, item in
            Task { photo = try? await item?.loadTransferable(type: Data.self) }
        }
        .alert("Almost there", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func post() async {
        guard let uid = session.uid else { return }
        var p = draft
        p.authorRole = role
        p.gigDate = p.isDated ? date : nil
        let problems = p.problems(hasPhoto: photo != nil)
        if !problems.isEmpty {
            error = problems.joined(separator: "\n")
            return
        }
        posting = true
        defer { posting = false }
        do {
            let posted = try await Social.publish(p, photo: photo, uid: uid, role: role)
            onPosted(posted)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
