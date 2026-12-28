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
    @EnvironmentObject private var session: Session
    @State private var bioExpanded = false

    init(identity: Identity, subtitle: String, headline: String = "", bio: String, genres: [String],
         work: [PortfolioItem], workTitle: String, stats: ProfileSocial,
         @ViewBuilder actions: () -> Actions, @ViewBuilder services: () -> Services,
         @ViewBuilder about: () -> About) {
        self.init(identity: identity, subtitle: subtitle, headline: headline, bio: bio, genres: genres,
                  work: work, workTitle: workTitle, stats: stats, actions: actions(),
                  services: services(), about: about())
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

    private var isMine: Bool { session.uid == identity.uid }
    private var tabs: [ProfileTab] { ProfileTab.shown(hasServices: services != nil) }

    var body: some View {
        ScrollView {
            cover
            VStack(alignment: .leading, spacing: 12) {
                header
                details
                // Compact buttons (Edit profile, New post, Follow, Message, Send a demo, Request a booking).
                actions.controlSize(.small)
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
    }

    // MARK: Header

    /// A band across the top: their first photo of their work, or their stage-light art, fading
    /// into black so the avatar can sit over its lower edge.
    private var cover: some View {
        // Their first work photo; for a venue with none, its profile picture (for venues made from
        // public listings, the Google photo).
        let link = work.first { $0.kind == .photo }?.url ?? (identity.role == .venue ? identity.photoURL : "")
        let photo = link.isEmpty ? nil : URL(string: link)
        return Group {
            if let photo {
                AsyncImage(url: photo) { img in img.resizable().scaledToFill() } placeholder: { StageArt(seed: identity.name) }
            } else {
                StageArt(seed: identity.name)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 132)
        .clipped()
        .overlay(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 16) {
            Avatar(url: identity.photoURL, name: identity.name, size: 86)
                .overlay(Circle().strokeBorder(Color.black, lineWidth: 4))
                .padding(.top, -52)
            HStack(spacing: 0) {
                count(stats.postCount, one: "post", many: "posts") { stats.tab = .posts }
                count(stats.followers, one: "follower", many: "followers") { stats.showing = .followers }
                count(stats.followingCount, one: "following", many: "following") { stats.showing = .following }
            }
            .buttonStyle(.plain)
        }
    }

    private func count(_ n: Int, one: String, many: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(stats.loaded ? "\(n)" : "–").font(.ui(.headline)).monospacedDigit()
                Text(n == 1 ? one : many).font(.ui(.caption)).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(n) \(n == 1 ? one : many)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(identity.name).font(.display(24, .heavy, relativeTo: .title2))
            if !subtitle.isEmpty { Text(subtitle).font(.ui(.subheadline)).foregroundStyle(Color.textSecondary) }
            let r = stats.rating
            if r.count > 0 {
                Button {
                    stats.tab = .reviews
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                        Text("\(r.short) · \(r.count == 1 ? "1 review" : "\(r.count) reviews")")
                    }
                    .font(.ui(.subheadline))
                }
                .buttonStyle(.plain)
            }
            let record = TrackRecord(stats.reviews, subjectRole: identity.role).label(subjectRole: identity.role)
            if !record.isEmpty {
                Label(record, systemImage: "checkmark.seal.fill")
                    .font(.ui(.subheadline))
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityLabel("Track record: \(record)")
            }
            if !headline.isEmpty { Text(headline).font(.ui(.subheadline).bold()) }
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

    private var workStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(workTitle).font(.ui(.subheadline).bold())
            PortfolioStrip(items: work)
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { t in
                let on = stats.tab == t
                Button {
                    stats.tab = t
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: on ? "\(t.icon).fill" : t.icon)
                            .font(.ui(.title3))
                            .foregroundStyle(on ? Color.primary : Color.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        Rectangle()
                            .fill(on ? Color.primary : Color.clear)
                            .frame(height: 1.5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder private var content: some View {
        switch stats.tab {
        case .posts:
            PostGrid(posts: stats.posts, loaded: stats.loaded,
                     emptyTitle: isMine ? "Share your first post" : "No posts yet",
                     emptyDetail: isMine ? "Photos and videos you post show up here, like a grid on Instagram. Tap New post to share one." : "When \(identity.name) posts, it shows up here.",
                     emptyIcon: "camera") { stats.removed($0) }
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
        case .about:
            VStack(alignment: .leading, spacing: 16) { about }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
    }

    @ViewBuilder private var reviews: some View {
        if stats.reviews.isEmpty {
            ContentUnavailableView(stats.loaded ? "No reviews yet" : "Loading…", systemImage: "star",
                                   description: Text("Reviews come from artists and venues after a gig booked on Artist Sphere."))
                .padding(.top, 20)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let r = stats.rating
                Text("\(r.short) ★ from \(r.count) \(r.count == 1 ? "review" : "reviews")")
                    .font(.ui(.headline))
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
         work: [PortfolioItem], workTitle: String, stats: ProfileSocial,
         @ViewBuilder actions: () -> Actions, @ViewBuilder about: () -> About) {
        self.init(identity: identity, subtitle: subtitle, headline: headline, bio: bio, genres: genres,
                  work: work, workTitle: workTitle, stats: stats, actions: actions(),
                  services: nil, about: about())
    }
}

// MARK: The grid

struct PostGrid: View {
    let posts: [Post]
    let loaded: Bool
    let emptyTitle: String
    let emptyDetail: String
    let emptyIcon: String
    var onRemoved: (String) -> Void = { _ in }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        if posts.isEmpty {
            if loaded {
                ContentUnavailableView(emptyTitle, systemImage: emptyIcon, description: Text(emptyDetail))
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
            Text(title).font(.ui(.subheadline).bold()).foregroundStyle(Color.textSecondary)
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.textSecondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
