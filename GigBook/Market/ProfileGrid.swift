import SwiftUI

// An Instagram-style profile page: photo and counts, name and bio, the buttons, the Work strip,
// then tabs: a grid of posts, services (artists only), reviews, a grid of posts the profile is
// tagged in, and the details.

struct ProfilePage<Actions: View, Services: View, About: View>: View {
    let identity: Identity
    /// "DJ · Washington"
    let subtitle: String
    /// "From $300" or "Capacity 250".
    var headline: String = ""
    let bio: String
    let genres: [String]
    let work: [PortfolioItem]
    let workTitle: String
    @ObservedObject var stats: ProfileSocial
    let actions: Actions
    /// The Services tab's content. Venue pages have none, so they don't show the tab.
    let services: Services?
    let about: About
    /// Live status for the cyan ring and tag ("Taking bookings", "Taking demos"), or nil for none.
    var live: String? = nil
    /// An artist's tracks, shown above the Work strip.
    var music: [Track] = []
    /// Opens New post; on your own profile the empty Posts grid shows a plus button for it.
    var onCompose: (() -> Void)? = nil
    @EnvironmentObject private var session: Session
    @State private var bioExpanded = false

    init(identity: Identity, subtitle: String, headline: String = "", bio: String, genres: [String],
         work: [PortfolioItem], workTitle: String, music: [Track] = [], stats: ProfileSocial, live: String? = nil,
         @ViewBuilder actions: () -> Actions, @ViewBuilder services: () -> Services,
         @ViewBuilder about: () -> About) {
        self.init(identity: identity, subtitle: subtitle, headline: headline, bio: bio, genres: genres,
                  work: work, workTitle: workTitle, stats: stats, actions: actions(),
                  services: services(), about: about())
        self.live = live
        self.music = music
    }

    fileprivate init(identity: Identity, subtitle: String, headline: String, bio: String, genres: [String],
                 work: [PortfolioItem], workTitle: String, stats: ProfileSocial,
                 actions: Actions, services: Services?, about: About) {
        self.identity = identity
        self.subtitle = subtitle
        self.headline = headline
        self.bio = bio
        self.genres = genres
        self.work = work
        self.workTitle = workTitle
        _stats = ObservedObject(wrappedValue: stats)
        self.actions = actions
        self.services = services
        self.about = about
    }

    /// Sets what the plus button on your empty Posts grid does (opens New post).
    func onNewPost(_ action: @escaping () -> Void) -> Self {
        var page = self
        page.onCompose = action
        return page
    }

    private var isMine: Bool { session.uid == identity.uid }
    private var tabs: [ProfileTab] { ProfileTab.shown(hasServices: services != nil, isMine: isMine) }

    var body: some View {
        ScrollView {
            cover
            VStack(alignment: .leading, spacing: 12) {
                header
                details
                // Compact buttons (Edit profile, New post, Follow, Message, Send a demo, Request a booking).
                actions.controlSize(.small)
                if !music.isEmpty { musicList }
                if !work.isEmpty { workStrip }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 12)

            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    content
                } header: {
                    tabBar
                }
            }
        }
        .background(Afterglow())
    }

    // MARK: Header

    /// The header (v2 design boards, board 6): a lit-up wash of magenta, pink and cyan with the name
    /// in huge faded Unbounded across it, or their first work photo under the same wash, fading into
    /// the page so the avatar can sit over its lower edge.
    private var cover: some View {
        // Their first work photo; for a venue with none, its profile picture.
        let link = work.first { $0.kind == .photo }?.url ?? (identity.role == .venue ? identity.photoURL : "")
        let photo = link.isEmpty ? nil : URL(string: link)
        // A plain fixed-height band; everything in it is drawn as overlays, which can't change the
        // band's size. (Laying the huge faded name out directly made the whole page as wide as the
        // name, so the profile looked zoomed in and cut off.)
        return LinearGradient(colors: [Color.neonMagenta.opacity(0.75), Color.brand.opacity(0.45), Color.laserCyan.opacity(0.35)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(maxWidth: .infinity)
            .frame(height: 170)
            .overlay {
                if let photo {
                    AsyncImage(url: photo) { img in img.resizable().scaledToFill().opacity(0.6) } placeholder: { Color.clear }
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(identity.name.uppercased())
                    .font(.display(96, .black, relativeTo: .largeTitle))
                    .foregroundStyle(.white.opacity(0.12))
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: -8, y: 18)
            }
            .clipped()
        .overlay(LinearGradient(colors: [.clear, Color.afterhours], startPoint: .center, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 16) {
            Avatar(url: identity.photoURL, name: identity.name, size: 92, live: live != nil)
                .background(Circle().fill(Color.afterhours).padding(-4))
                .padding(.top, -56)
            Spacer(minLength: 0)
        }
    }

    /// Short mono readouts instead of a paragraph (posts, followers, following), each one tappable.
    private var readouts: some View {
        HStack(spacing: 16) {
            count(stats.postCount, one: "post", many: "posts") { stats.tab = .posts }
            count(stats.followers, one: "follower", many: "followers") { stats.showing = .followers }
            count(stats.followingCount, one: "following", many: "following") { stats.showing = .following }
        }
        .font(.mono(13, .semibold, relativeTo: .footnote))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .buttonStyle(.plain)
    }

    /// The star rating, right after the kind and city ("DJ · Chicago ★★★★☆ 4.2 (9)"). Always shown,
    /// out of 5: empty stars until the first review. Tapping it opens the Reviews tab.
    private var ratingButton: some View {
        let r = stats.rating
        return Button { stats.tab = .reviews } label: {
            HStack(spacing: 6) {
                RatingStars(rating: r, font: .system(size: 11))
                Text(r.count == 0 ? "NO REVIEWS" : "\(r.short) (\(r.count))").foregroundStyle(Color.laserCyan)
            }
            .font(.mono(13, .semibold, relativeTo: .footnote))
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.count == 0 ? "No reviews yet" : "\(r.short) out of 5 stars from \(r.count) reviews")
    }

    private func count(_ n: Int, one: String, many: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("\(stats.loaded ? "\(n)" : "–") \((n == 1 ? one : many).uppercased())")
                .foregroundStyle(.white)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(n) \(n == 1 ? one : many)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(identity.name).font(.display(26, .heavy, relativeTo: .title2)).lineLimit(2).minimumScaleFactor(0.7)
                if let live { StatusTag(text: live, color: .laserCyan, glow: true) }
            }
            HStack(spacing: 10) {
                if !subtitle.isEmpty {
                    Text(subtitle).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                ratingButton
            }
            // Scrolls sideways if the numbers are ever wider than the phone, instead of widening the page.
            ScrollView(.horizontal, showsIndicators: false) { readouts.padding(.vertical, 2) }
            let record = TrackRecord(stats.reviews, subjectRole: identity.role).label(subjectRole: identity.role)
            if !record.isEmpty {
                Label(record, systemImage: "checkmark.seal.fill")
                    .font(.ui(.subheadline))
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityLabel("Track record: \(record)")
            }
            if !headline.isEmpty { Text(headline).font(.mono(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.brandSecondary) }
            if !bio.isEmpty {
                Text(bio)
                    .font(.ui(.subheadline))
                    .lineLimit(bioExpanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .onTapGesture { bioExpanded.toggle() }
            }
            if !genres.isEmpty { GenreTags(genres: genres).padding(.top, 2) }
        }
    }

    private var musicList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Music").font(.ui(.subheadline).bold())
            MusicList(tracks: music)
        }
    }

    private var workStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(workTitle).font(.ui(.subheadline).bold())
            PortfolioStrip(items: work)
        }
    }

    // MARK: Tabs

    /// Profile tabs with labels (v2 design boards, board 6), the chosen one white with a pink
    /// underline.
    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(tabs, id: \.self) { t in
                    let on = stats.tab == t
                    Button {
                        stats.tab = t
                    } label: {
                        VStack(spacing: 8) {
                            Text(t.label)
                                .font(.ui(.subheadline).weight(on ? .bold : .medium))
                                .foregroundStyle(on ? Color.white : Color.textSecondary)
                            Capsule()
                                .fill(on ? Color.brand : Color.clear)
                                .frame(height: 2.5)
                                .shadow(color: on ? Color.brand : .clear, radius: 4)
                        }
                        .fixedSize()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal)
            .padding(.top, 10)
        }
        .background(Color.afterhours)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.border).frame(height: 1) }
    }

    @ViewBuilder private var content: some View {
        switch stats.tab {
        case .posts:
            PostGrid(posts: stats.posts, loaded: stats.loaded,
                     emptyTitle: isMine ? "Share your first post" : "No posts yet",
                     emptyDetail: isMine ? "Photos and videos you post show up here, like a grid on Instagram. Tap + to share one." : "When \(identity.name) posts, it shows up here.",
                     emptyIcon: isMine ? "plus" : "camera",
                     onAdd: isMine ? onCompose : nil) { stats.removed($0) }
        case .tagged:
            PostGrid(posts: stats.tagged, loaded: stats.loaded,
                     emptyTitle: isMine ? "Photos and videos of you" : "No tagged posts",
                     emptyDetail: isMine ? "When an artist or venue tags you in a post, it shows up here, with where it was." : "When people tag \(identity.name) in a post, it shows up here.",
                     emptyIcon: "person.crop.square") { stats.removed($0) }
        case .events, .services:
            // One tab for an artist's tickets and their services and prices: tickets on top, then
            // the services under a divider. Venues have no services, so they see just the tickets.
            VStack(alignment: .leading, spacing: 0) {
                if services != nil {
                    Text("Tickets").font(.ui(.title3).bold()).padding([.horizontal, .top])
                }
                ProfileEventsTab(events: TicketMath.upcoming(stats.events), loaded: stats.loaded,
                                 isMine: isMine, name: identity.name, compact: services != nil)
                if let services {
                    Divider().padding(.horizontal)
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Services & prices").font(.ui(.title3).bold())
                        services
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
        case .reviews:
            reviews
        case .saved:
            SavedProfilesList(embedded: true)
        case .about:
            VStack(alignment: .leading, spacing: 16) { about }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }

    @ViewBuilder private var reviews: some View {
        if stats.reviews.isEmpty {
            // The star system with nothing in it yet: five empty stars, out of 5.
            VStack(spacing: 10) {
                RatingStars(rating: RatingSummary([]), font: .system(size: 30))
                Text(stats.loaded ? "No reviews yet" : "Loading…").font(.ui(.headline))
                Text("Ratings are out of 5 stars. Artists and venues rate each other here after a gig booked on Artist Sphere.")
                    .font(.ui(.subheadline))
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 36)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let r = stats.rating
                HStack(spacing: 8) {
                    RatingStars(rating: r, font: .ui(.headline))
                    Text("\(r.short) out of 5 · \(r.count) \(r.count == 1 ? "review" : "reviews")")
                        .font(.ui(.headline))
                }
                .padding([.horizontal, .top])
                Text("Every review comes from a gig booked and played through Artist Sphere.")
                    .font(.ui(.caption))
                    .foregroundStyle(Color.textSecondary)
                    .padding([.horizontal, .bottom])
                ForEach(stats.reviews) { review in
                    ReviewRow(review: review)
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                    Divider().padding(.leading)
                }
            }
        }
    }
}

extension ProfilePage where Services == EmptyView {
    /// A page without a Services tab (venues).
    init(identity: Identity, subtitle: String, headline: String = "", bio: String, genres: [String],
         work: [PortfolioItem], workTitle: String, stats: ProfileSocial, live: String? = nil,
         @ViewBuilder actions: () -> Actions, @ViewBuilder about: () -> About) {
        self.init(identity: identity, subtitle: subtitle, headline: headline, bio: bio, genres: genres,
                  work: work, workTitle: workTitle, stats: stats, actions: actions(),
                  services: nil, about: about())
        self.live = live
    }
}

// MARK: The grid

struct PostGrid: View {
    let posts: [Post]
    let loaded: Bool
    let emptyTitle: String
    let emptyDetail: String
    let emptyIcon: String
    /// When set, the empty grid shows a round plus button in place of the icon (opens New post).
    var onAdd: (() -> Void)? = nil
    var onRemoved: (String) -> Void = { _ in }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        if posts.isEmpty {
            if loaded {
                ContentUnavailableView {
                    if let onAdd {
                        VStack(spacing: 14) {
                            Button(action: onAdd) {
                                Image(systemName: "plus")
                                    .font(.system(size: 30, weight: .bold))
                                    .foregroundStyle(Color.onBrand)
                                    .frame(width: 68, height: 68)
                                    .background(Circle().fill(Color.brand))
                                    .shadow(color: Color.brand.opacity(0.6), radius: 10)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("New post")
                            Text(emptyTitle)
                        }
                    } else {
                        Label(emptyTitle, systemImage: emptyIcon)
                    }
                } description: {
                    Text(emptyDetail)
                }
                .padding(.top, 20)
            } else {
                ProgressView().padding(.top, 40)
            }
        } else {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(posts) { p in
                    NavigationLink {
                        PostDetail(post: p) { onRemoved(p.id) }
                    } label: {
                        PostTile(post: p)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// One square in the grid: the first photo or video still, or the text or gig for posts without one.
struct PostTile: View {
    let post: Post

    var body: some View {
        let media = post.mediaItems
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { face(media) }
            .clipped()
            .overlay(alignment: .topTrailing) { badge(media) }
            .overlay(alignment: .bottomLeading) {
                if let place = post.place {
                    Label(place.name, systemImage: "mappin")
                        .font(.ui(.caption2).bold())
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibility(media))
    }

    @ViewBuilder private func face(_ media: [PortfolioItem]) -> some View {
        if let first = media.first {
            AsyncImage(url: URL(string: first.previewURL)) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color.brand.opacity(0.1)
            }
        } else if post.isDated {
            ZStack {
                LinearGradient.brandFade
                VStack(spacing: 4) {
                    Image(systemName: post.kind.icon).font(.ui(.title3))
                    Text(post.kind.label.uppercased()).font(.ui(.caption2).bold())
                    if let d = post.gigDate {
                        Text(d.formatted(.dateTime.month(.abbreviated).day())).font(.ui(.headline))
                    }
                }
                .foregroundStyle(Color.onBrand)
                .padding(6)
            }
        } else {
            ZStack {
                Color.brand.opacity(0.12)
                Text(post.text.isEmpty ? post.link : post.text)
                    .font(.ui(.caption))
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
                    .padding(8)
            }
        }
    }

    @ViewBuilder private func badge(_ media: [PortfolioItem]) -> some View {
        let icon: String? = media.count > 1 ? "square.fill.on.square.fill"
            : media.first?.kind == .video ? "play.fill"
            : nil
        HStack(spacing: 4) {
            if post.isDated && !media.isEmpty { Image(systemName: post.kind.icon) }
            if let icon { Image(systemName: icon) }
        }
        .font(.ui(.caption).bold())
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 2)
        .padding(6)
    }

    private func accessibility(_ media: [PortfolioItem]) -> String {
        var parts: [String] = []
        if post.isDated { parts.append(post.kind.label) }
        if media.count > 1 {
            parts.append("\(media.count) photos and videos")
        } else if let m = media.first {
            parts.append(m.kind == .video ? "Video" : "Photo")
        }
        if !post.text.isEmpty { parts.append(String(post.text.prefix(80))) }
        if let place = post.place { parts.append("at \(place.name)") }
        parts.append("by \(post.authorName)")
        return parts.joined(separator: ", ")
    }
}

// MARK: Pieces for the header and the About tab

/// Follow and Message, under someone else's profile header. Fans (no profile, so they don't follow)
/// get a way to the shows and tickets, and Message.
struct FollowButtons: View {
    @ObservedObject var stats: ProfileSocial
    let target: Identity
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var social: SocialModel
    @State private var working = false
    @State private var error: String?

    private var isFollowing: Bool { social.following.contains(target.uid) }

    var body: some View {
        if session.role == .fan {
            HStack {
                Button {
                    stats.tab = .events
                } label: {
                    Label("Shows and tickets", systemImage: "ticket").frame(maxWidth: .infinity)
                }
                .buttonStyle(.brand)
                .foregroundStyle(Color.onBrand)
                MessageButton(stats: stats)
            }
        } else {
            followAndMessage
        }
    }

    private var followAndMessage: some View {
        HStack {
            if isFollowing {
                Button { Task { await toggle() } } label: { Text("Following").frame(maxWidth: .infinity) }
                    .buttonStyle(.brandOutline)
                    .disabled(working)
            } else {
                Button { Task { await toggle() } } label: { Label("Follow", systemImage: "plus").frame(maxWidth: .infinity) }
                    .buttonStyle(.brand)
                    .foregroundStyle(Color.onBrand)
                    .disabled(working)
            }
            MessageButton(stats: stats)
        }
        .alert("Artist Sphere", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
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

/// A titled card on the About tab.
struct AboutSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.mono(11, .semibold, relativeTo: .caption)).tracking(1.5).foregroundStyle(Color.brandSecondary)
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .plainCard(cornerRadius: 20)
        }
    }
}
