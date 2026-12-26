import FirebaseFirestore
import FirebaseStorage
import Foundation

/// Reads and writes for posts, likes, comments, follows and reviews. The layout is described in
/// GigBook/Logic/Social.swift; firebase/firestore.rules checks every write.
enum Social {
    private static var db: Firestore { Backend.db }
    private static var postsRef: CollectionReference { db.collection("posts") }

    private static func decode<T: Decodable>(_ doc: DocumentSnapshot, as type: T.Type) -> T? {
        // .estimate: a write that hasn't reached the server yet still has a date.
        try? doc.data(as: T.self, with: .estimate)
    }

    private static func run<T: Decodable>(_ q: Query, as type: T.Type) async throws -> [T] {
        try await q.getDocuments().documents.compactMap { decode($0, as: T.self) }
    }

    static func postPhotoPath(_ uid: String, _ postId: String) -> String { "posts/\(uid)/\(postId).jpg" }

    static let needsProfile = MarketError(message: "Set up your profile first (Profile tab), so people know who's posting.")

    /// Your name, photo and city as they are on your profile right now.
    static func identity(uid: String, role: Role) async throws -> Identity? {
        switch role {
        case .artist:
            guard let a = try await Market.artist(uid), !a.name.isEmpty else { return nil }
            return a.identity
        case .venue:
            guard let v = try await Market.venue(uid), !v.name.isEmpty else { return nil }
            return v.identity
        case .label:
            guard let l = try await Market.label(uid), !l.name.isEmpty else { return nil }
            return l.identity
        case .fan:
            // No profile page; the name and photo on their fan card, for messages only.
            return try await Connect.fanCard(uid)
        }
    }

    // MARK: Posts

    /// Uploads the photos and videos, then posts with the byline from the current profile (the
    /// rules check it matches), then lets everyone tagged know. Returns the post. If anything fails,
    /// the files uploaded so far are deleted again. `onStatus` gets a line to show and, while a
    /// video uploads, its progress.
    static func publish(_ draft: Post, media: [DraftMedia], uid: String, role: Role,
                        onStatus: @escaping @MainActor (String, Double?) -> Void = { _, _ in }) async throws -> Post {
        guard let me = try await identity(uid: uid, role: role) else { throw needsProfile }
        let ref = postsRef.document()
        var p = draft
        p.id = ref.documentID
        p.authorId = me.uid
        p.authorRole = me.role
        p.authorName = me.name
        p.authorPhotoURL = me.photoURL
        p.authorCity = me.city
        let picked = Market.photosEnabled ? Array(media.prefix(Post.maxMedia)) : []
        var uploaded: [PortfolioItem] = []
        do {
            for (n, m) in picked.enumerated() {
                let of = picked.count > 1 ? " \(n + 1) of \(picked.count)" : ""
                switch m.source {
                case .photo(let data):
                    await onStatus("Uploading photo\(of)…", nil)
                    uploaded.append(try await Market.uploadPortfolioPhoto(data, uid: uid, folder: Post.mediaFolder))
                case .video(let file):
                    let line = "Shrinking and uploading video\(of)…"
                    await onStatus(line, nil)
                    uploaded.append(try await Market.uploadPortfolioVideo(file, uid: uid, folder: Post.mediaFolder,
                                                                          keepSource: true) { onStatus(line, $0) })
                }
            }
            await onStatus("Posting…", nil)
            p.media = uploaded
            p = p.prepared()
            var data = try Firestore.Encoder().encode(p)
            data["createdAt"] = FieldValue.serverTimestamp()
            try await ref.setData(data)
        } catch {
            await Market.deletePortfolioFiles(uploaded, uid: uid, folder: Post.mediaFolder)
            throw error
        }
        p.createdAt = Date()
        for t in p.tagList {
            await Connect.notify(.tag, to: t.uid, from: me, postId: p.id, text: p.text)
        }
        return p
    }

    static func feed(_ scope: FeedScope, role: Role, following: [String]) async throws -> [Post] {
        switch scope {
        case .everyone:
            return try await run(postsRef.order(by: "createdAt", descending: true).limit(to: 60), as: Post.self)
        case .gigs:
            let q = postsRef.whereField("kind", isEqualTo: FeedScope.gigKind(for: role).rawValue)
                .order(by: "createdAt", descending: true).limit(to: 100)
            return try await run(q, as: Post.self)
        case .following:
            var pages: [[Post]] = []
            for ids in Feed.chunks(following) {
                let q = postsRef.whereField("authorId", in: ids).order(by: "createdAt", descending: true).limit(to: 60)
                pages.append(try await run(q, as: Post.self))
            }
            return Feed.merge(pages)
        }
    }

    static func post(_ id: String) async throws -> Post? {
        guard !id.isEmpty else { return nil }
        let snap = try await postsRef.document(id).getDocument()
        return snap.exists ? decode(snap, as: Post.self) : nil
    }

    static func posts(by uid: String) async throws -> [Post] {
        try await run(postsRef.whereField("authorId", isEqualTo: uid).order(by: "createdAt", descending: true).limit(to: 60),
                      as: Post.self)
    }

    /// Posts other people tagged `uid` in, for the Tagged tab on their profile.
    static func posts(taggedIn uid: String) async throws -> [Post] {
        try await run(postsRef.whereField("tagged", arrayContains: uid).order(by: "createdAt", descending: true).limit(to: 60),
                      as: Post.self)
    }

    static func postCount(of uid: String) async throws -> Int {
        try await postsRef.whereField("authorId", isEqualTo: uid).count.getAggregation(source: .server).count.intValue
    }

    static func delete(_ post: Post) async throws {
        try await postsRef.document(post.id).delete()
        if let media = post.media, !media.isEmpty {
            await Market.deletePortfolioFiles(media, uid: post.authorId, folder: Post.mediaFolder)
        } else if !post.photoURL.isEmpty {
            try? await Storage.storage().reference().child(postPhotoPath(post.authorId, post.id)).delete()
        }
    }

    /// Takes `uid`'s tag off someone else's post (the rules let a tagged person do only that).
    /// Reads the post fresh, since the rules compare against what's saved.
    static func untag(_ postId: String, uid: String) async throws {
        let ref = postsRef.document(postId)
        let snap = try await ref.getDocument(source: .server)
        guard snap.exists, let p = decode(snap, as: Post.self), p.isTagged(uid) else { return }
        let encoder = Firestore.Encoder()
        let tags = try p.tagList.filter { $0.uid != uid }.map { try encoder.encode($0) }
        try await ref.updateData(["tags": tags, "tagged": (p.tagged ?? []).filter { $0 != uid }])
        await Connect.unnotify(Activity.docId(.tag, from: p.authorId, to: uid, postId: postId))
    }

    // MARK: Likes

    /// Which of these posts `uid` has liked.
    static func liked(_ postIDs: [String], uid: String) async -> Set<String> {
        let posts = postsRef
        return await withTaskGroup(of: String?.self) { group in
            for id in postIDs {
                group.addTask {
                    let snap = try? await posts.document(id).collection("likes").document(uid).getDocument()
                    return snap?.exists == true ? id : nil
                }
            }
            var out = Set<String>()
            for await id in group {
                if let id { out.insert(id) }
            }
            return out
        }
    }

    /// The like and the post's count change together, or not at all.
    static func setLike(_ on: Bool, post: String, uid: String) async throws {
        let p = postsRef.document(post)
        let like = p.collection("likes").document(uid)
        let batch = db.batch()
        if on {
            batch.setData(["uid": uid, "at": FieldValue.serverTimestamp()], forDocument: like)
            batch.updateData(["likeCount": FieldValue.increment(Int64(1))], forDocument: p)
        } else {
            batch.deleteDocument(like)
            batch.updateData(["likeCount": FieldValue.increment(Int64(-1))], forDocument: p)
        }
        try await batch.commit()
    }

    // MARK: Comments

    static func listenComments(post: String, onChange: @escaping @MainActor ([Comment]) -> Void) -> ListenerRegistration {
        postsRef.document(post).collection("comments")
            .order(by: "at")
            .limit(toLast: 300)
            .addSnapshotListener { snap, _ in
                let list = snap?.documents.compactMap { decode($0, as: Comment.self) } ?? []
                Task { @MainActor in onChange(list) }
            }
    }

    /// Comments, then lets the post's author know in their activity list.
    static func comment(_ text: String, on post: Post, uid: String, role: Role) async throws {
        guard let me = try await identity(uid: uid, role: role) else { throw needsProfile }
        let body = String(text.trimmed.prefix(Comment.maxLength))
        let p = postsRef.document(post.id)
        let ref = p.collection("comments").document()
        let batch = db.batch()
        batch.setData([
            "id": ref.documentID,
            "from": me.uid,
            "fromRole": me.role.rawValue,
            "fromName": me.name,
            "fromPhotoURL": me.photoURL,
            "text": body,
            "at": FieldValue.serverTimestamp(),
        ], forDocument: ref)
        batch.updateData(["commentCount": FieldValue.increment(Int64(1))], forDocument: p)
        try await batch.commit()
        await Connect.notify(.comment, to: post.authorId, from: me, postId: post.id, ref: ref.documentID, text: body)
    }

    static func deleteComment(_ c: Comment, on post: String) async throws {
        let p = postsRef.document(post)
        let batch = db.batch()
        batch.deleteDocument(p.collection("comments").document(c.id))
        batch.updateData(["commentCount": FieldValue.increment(Int64(-1))], forDocument: p)
        try await batch.commit()
        await Connect.unnotify(Activity.docId(.comment, from: c.from, to: "", ref: c.id))
    }

    // MARK: Follows

    static func following(of uid: String) async throws -> [Follow] {
        try await run(db.collection("follows").whereField("follower", isEqualTo: uid).limit(to: 500), as: Follow.self)
    }

    static func followers(of uid: String) async throws -> [Follow] {
        try await run(db.collection("follows").whereField("target", isEqualTo: uid).limit(to: 500), as: Follow.self)
    }

    static func counts(of uid: String) async throws -> (followers: Int, following: Int) {
        let follows = db.collection("follows")
        let a = try await follows.whereField("target", isEqualTo: uid).count.getAggregation(source: .server)
        let b = try await follows.whereField("follower", isEqualTo: uid).count.getAggregation(source: .server)
        return (a.count.intValue, b.count.intValue)
    }

    static func follow(_ target: Identity, uid: String, role: Role) async throws {
        guard let me = try await identity(uid: uid, role: role) else {
            throw MarketError(message: "Set up your profile first (Profile tab), so people can see who's following them.")
        }
        let id = Follow.docId(follower: me.uid, target: target.uid)
        try await db.collection("follows").document(id).setData([
            "id": id,
            "follower": me.uid,
            "followerRole": me.role.rawValue,
            "followerName": me.name,
            "followerPhotoURL": me.photoURL,
            "target": target.uid,
            "targetRole": target.role.rawValue,
            "targetName": String(target.name.prefix(80)),
            "targetPhotoURL": String(target.photoURL.prefix(300)),
            "at": FieldValue.serverTimestamp(),
        ])
    }

    static func unfollow(_ target: String, uid: String) async throws {
        try await db.collection("follows").document(Follow.docId(follower: uid, target: target)).delete()
    }

    // MARK: Reviews

    /// Average stars per profile, from the most recent reviews, for Discover's rating filter and sort.
    /// Loaded only when someone filters or sorts by rating.
    static func ratingsBySubject() async throws -> [String: RatingSummary] {
        let recent = try await run(db.collection("reviews").order(by: "at", descending: true).limit(to: 1000), as: Review.self)
        return Ratings.bySubject(recent)
    }

    static func reviews(of uid: String) async throws -> [Review] {
        try await run(db.collection("reviews").whereField("subject", isEqualTo: uid).order(by: "at", descending: true).limit(to: 50),
                      as: Review.self)
    }

    /// The review `uid` left on this booking, if any.
    static func review(booking: String, by uid: String) async -> Review? {
        guard let snap = try? await db.collection("reviews").document(Review.docId(booking: booking, reviewer: uid)).getDocument(),
              snap.exists else { return nil }
        return decode(snap, as: Review.self)
    }

    static func leave(_ r: Review) async throws {
        try await db.collection("reviews").document(r.id).setData([
            "id": r.id,
            "bookingId": r.bookingId,
            "reviewer": r.reviewer,
            "reviewerRole": r.reviewerRole.rawValue,
            "reviewerName": r.reviewerName,
            "subject": r.subject,
            "stars": r.stars,
            "text": r.text,
            "at": FieldValue.serverTimestamp(),
        ])
        let me = try? await identity(uid: r.reviewer, role: r.reviewerRole)
        await Connect.notify(.review, to: r.subject, from: me, ref: r.bookingId, text: r.text, stars: r.stars)
    }

    // MARK: Venues (for artists' Discover tab)

    static func venues() async throws -> [VenueProfile] {
        try await run(db.collection("venues").whereField("published", isEqualTo: true)
            .order(by: "updatedAt", descending: true).limit(to: 1000), as: VenueProfile.self)
    }

    // MARK: Labels (Discover's Labels tab)

    static func labels() async throws -> [LabelProfile] {
        try await run(db.collection("labels").whereField("published", isEqualTo: true)
            .order(by: "updatedAt", descending: true).limit(to: 500), as: LabelProfile.self)
    }

    // MARK: Deleting an account

    /// Removes everything this account posted or followed. Best effort: each step carries on if one fails.
    static func deleteEverything(of uid: String) async {
        if let snap = try? await postsRef.whereField("authorId", isEqualTo: uid).getDocuments() {
            for d in snap.documents {
                if let p = decode(d, as: Post.self) { try? await delete(p) } else { try? await d.reference.delete() }
            }
        }
        // Tags on other people's posts.
        if let snap = try? await postsRef.whereField("tagged", arrayContains: uid).getDocuments() {
            for d in snap.documents { try? await untag(d.documentID, uid: uid) }
        }
        for field in ["follower", "target"] {
            if let snap = try? await db.collection("follows").whereField(field, isEqualTo: uid).getDocuments() {
                for d in snap.documents { try? await d.reference.delete() }
            }
        }
        if let snap = try? await db.collection("reviews").whereField("reviewer", isEqualTo: uid).getDocuments() {
            for d in snap.documents { try? await d.reference.delete() }
        }
        // Comments and likes on other people's posts, with the post's count brought down too.
        let groups: [(collection: String, field: String, counter: String)] = [("comments", "from", "commentCount"), ("likes", "uid", "likeCount")]
        for g in groups {
            guard let snap = try? await db.collectionGroup(g.collection).whereField(g.field, isEqualTo: uid).getDocuments() else { continue }
            for d in snap.documents {
                let batch = db.batch()
                batch.deleteDocument(d.reference)
                if let post = d.reference.parent.parent {
                    batch.updateData([g.counter: FieldValue.increment(Int64(-1))], forDocument: post)
                }
                // The post may be gone already; then just the comment or like is deleted.
                if (try? await batch.commit()) == nil { try? await d.reference.delete() }
            }
        }
    }
}

/// The signed-in user's social state: how they appear, who they follow, what they've liked.
@MainActor
final class SocialModel: ObservableObject {
    @Published private(set) var me: Identity?
    @Published private(set) var following: Set<String> = []
    @Published private(set) var liked: Set<String> = []
    private var checkedLikes: Set<String> = []
    private var uid = ""
    private var role: Role = .artist

    func start(uid: String, role: Role) {
        guard self.uid != uid else { return }
        stop()
        self.uid = uid
        self.role = role
        Task { await refresh() }
    }

    func stop() {
        uid = ""
        me = nil
        following = []
        liked = []
        checkedLikes = []
    }

    func refresh() async {
        guard !uid.isEmpty else { return }
        me = try? await Social.identity(uid: uid, role: role)
        if let list = try? await Social.following(of: uid) { following = Set(list.map(\.target)) }
    }

    /// Looks up likes for posts not checked yet.
    func loadLikes(for posts: [Post]) async {
        guard !uid.isEmpty else { return }
        let new = posts.map(\.id).filter { !checkedLikes.contains($0) }
        guard !new.isEmpty else { return }
        checkedLikes.formUnion(new)
        liked.formUnion(await Social.liked(new, uid: uid))
    }

    /// Likes or unlikes; returns true if it's now liked. Puts it back if the write fails.
    func toggleLike(_ post: Post) async throws -> Bool {
        let on = !liked.contains(post.id)
        if on { liked.insert(post.id) } else { liked.remove(post.id) }
        do {
            try await Social.setLike(on, post: post.id, uid: uid)
        } catch {
            if on { liked.remove(post.id) } else { liked.insert(post.id) }
            throw error
        }
        let notice = Activity.docId(.like, from: uid, to: post.authorId, postId: post.id)
        if on {
            if me == nil { await refresh() }
            await Connect.notify(.like, to: post.authorId, from: me, postId: post.id)
        } else {
            await Connect.unnotify(notice)
        }
        return on
    }

    /// Follows or unfollows; returns true if now following.
    func toggleFollow(_ target: Identity) async throws -> Bool {
        if following.contains(target.uid) {
            try await Social.unfollow(target.uid, uid: uid)
            following.remove(target.uid)
            await Connect.unnotify(Activity.docId(.follow, from: uid, to: target.uid))
            return false
        }
        try await Social.follow(target, uid: uid, role: role)
        following.insert(target.uid)
        if me == nil { await refresh() }
        await Connect.notify(.follow, to: target.uid, from: me)
        return true
    }
}

/// One profile's followers, following, reviews, posts and tagged posts, for its page.
@MainActor
final class ProfileSocial: ObservableObject {
    let uid: String
    @Published var followers = 0
    @Published var followingCount = 0
    @Published var postCount = 0
    @Published var reviews: [Review] = []
    @Published var posts: [Post] = []
    /// Other people's posts this profile is tagged in.
    @Published var tagged: [Post] = []
    /// Events this profile sells tickets to (the Events tab shows the upcoming ones).
    @Published var events: [EventListing] = []
    @Published var loaded = false
    /// Set to show the followers or following list.
    @Published var showing: FollowList.Mode?
    /// Set to open the chat with this profile.
    @Published var messaging = false
    @Published var tab: ProfileTab = .posts

    init(uid: String) { self.uid = uid }

    var rating: RatingSummary { RatingSummary(reviews) }

    func load(blocked: Set<String>) async {
        guard !uid.isEmpty else { return }
        let id = uid
        async let counts = try? Social.counts(of: id)
        async let count = try? Social.postCount(of: id)
        async let reviewList = try? Social.reviews(of: id)
        async let postList = try? Social.posts(by: id)
        async let taggedList = try? Social.posts(taggedIn: id)
        async let eventList = try? Tickets.events(by: id)
        if let c = await counts {
            followers = c.followers
            followingCount = c.following
        }
        reviews = (await reviewList ?? []).filter { !blocked.contains($0.reviewer) }
        posts = ProfileGrid.visible(await postList ?? [], blocked: blocked)
        tagged = ProfileGrid.visible(await taggedList ?? [], blocked: blocked)
        events = await eventList ?? []
        postCount = max(await count ?? 0, posts.count)
        loaded = true
    }

    /// A post made from this page (your own profile), shown straight away.
    func added(_ p: Post) {
        posts.insert(p, at: 0)
        postCount += 1
    }

    func removed(_ id: String) {
        if posts.contains(where: { $0.id == id }) { postCount = max(0, postCount - 1) }
        posts.removeAll { $0.id == id }
        tagged.removeAll { $0.id == id }
    }
}
