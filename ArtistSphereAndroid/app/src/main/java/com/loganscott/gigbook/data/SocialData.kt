package com.loganscott.gigbook.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.firebase.firestore.AggregateSource
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.Source
import com.loganscott.gigbook.logic.*
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.tasks.await

/** Reads and writes for posts, likes, comments, follows and reviews. firebase/firestore.rules checks every write. */
object Social {
    private val db get() = Backend.db
    private val posts get() = db.collection("posts")

    private suspend fun run(q: Query) = q.get().await().documents.mapNotNull { it.fields() }

    val needsProfile = MarketError("Set up your profile first (Profile tab), so people know who's posting.")

    /** Your name, photo and city as they are on your profile right now. */
    suspend fun identity(uid: String, role: Role): Identity? = when (role) {
        Role.ARTIST -> Market.artist(uid)?.takeIf { it.name.isNotEmpty() }?.identity
        Role.VENUE -> Market.venue(uid)?.takeIf { it.name.isNotEmpty() }?.identity
        Role.LABEL -> Market.label(uid)?.takeIf { it.name.isNotEmpty() }?.identity
        // No profile page; the name and photo on their fan card, for messages only.
        Role.FAN -> Connect.fanCard(uid)
    }

    // MARK: Posts

    /**
     * Uploads the photos and videos, then posts with the byline from the current profile (the rules
     * check it matches), then lets everyone tagged know. If anything fails, the files uploaded so far
     * are deleted again. `onStatus` gets a line to show and, while a video uploads, its progress.
     */
    suspend fun publish(draft: Post, media: List<DraftMedia>, uid: String, role: Role,
                        onStatus: (String, Float?) -> Unit = { _, _ -> }): Post {
        val me = identity(uid, role) ?: throw needsProfile
        val ref = posts.document()
        val picked = media.take(Post.MAX_MEDIA)
        val uploaded = mutableListOf<PortfolioItem>()
        var p = draft.copy(id = ref.id, authorId = me.uid, authorRole = me.role, authorName = me.name,
            authorPhotoURL = me.photoURL, authorCity = me.city)
        try {
            picked.forEachIndexed { n, m ->
                val of = if (picked.size > 1) " ${n + 1} of ${picked.size}" else ""
                if (m.isVideo) {
                    val line = "Shrinking and uploading video$of…"
                    onStatus(line, null)
                    uploaded += Uploads.video(m.uri, uid, Post.MEDIA_FOLDER) { onStatus(line, it) }
                } else {
                    onStatus("Uploading photo$of…", null)
                    uploaded += Uploads.photo(m.uri, uid, Post.MEDIA_FOLDER)
                }
            }
            onStatus("Posting…", null)
            p = p.copy(media = uploaded).prepared()
            ref.set(Codec.postMap(p)).await()
        } catch (e: Exception) {
            Uploads.deleteFiles(uploaded, uid, Post.MEDIA_FOLDER)
            throw e
        }
        for (t in p.tagList) Connect.notify(ActivityKind.TAG, t.uid, me, postId = p.id, text = p.text)
        return p.copy(createdAt = java.time.Instant.now())
    }

    suspend fun feed(scope: FeedScope, role: Role, following: List<String>): List<Post> = when (scope) {
        FeedScope.EVERYONE -> run(posts.orderBy("createdAt", Query.Direction.DESCENDING).limit(60)).map(Codec::post)
        FeedScope.GIGS -> run(posts.whereEqualTo("kind", FeedScope.gigKind(role).raw)
            .orderBy("createdAt", Query.Direction.DESCENDING).limit(100)).map(Codec::post)
        FeedScope.FOLLOWING -> Feed.merge(Feed.chunks(following).map { ids ->
            run(posts.whereIn("authorId", ids).orderBy("createdAt", Query.Direction.DESCENDING).limit(60)).map(Codec::post)
        })
    }

    suspend fun post(id: String): Post? {
        if (id.isEmpty()) return null
        return posts.document(id).get().await().takeIf { it.exists() }?.fields()?.let(Codec::post)
    }

    suspend fun posts(by: String) =
        run(posts.whereEqualTo("authorId", by).orderBy("createdAt", Query.Direction.DESCENDING).limit(60)).map(Codec::post)

    /** Posts other people tagged `uid` in, for the Tagged tab on their profile. */
    suspend fun postsTagging(uid: String) =
        run(posts.whereArrayContains("tagged", uid).orderBy("createdAt", Query.Direction.DESCENDING).limit(60)).map(Codec::post)

    suspend fun postCount(of: String) =
        posts.whereEqualTo("authorId", of).count().get(AggregateSource.SERVER).await().count.toInt()

    suspend fun delete(post: Post) {
        posts.document(post.id).delete().await()
        val media = post.media
        if (!media.isNullOrEmpty()) Uploads.deleteFiles(media, post.authorId, Post.MEDIA_FOLDER)
        else if (post.photoURL.isNotEmpty()) runCatching {
            Backend.storage.reference.child("posts/${post.authorId}/${post.id}.jpg").delete().await()
        }
    }

    /** Takes `uid`'s tag off someone else's post (the rules let a tagged person do only that). */
    suspend fun untag(postId: String, uid: String) {
        val ref = posts.document(postId)
        val p = ref.get(Source.SERVER).await().takeIf { it.exists() }?.fields()?.let(Codec::post) ?: return
        if (!p.isTagged(uid)) return
        ref.update(mapOf(
            "tags" to p.tagList.filter { it.uid != uid }.map(Codec::tagMap),
            "tagged" to (p.tagged ?: emptyList()).filter { it != uid },
        )).await()
        Connect.unnotify(Activity.docId(ActivityKind.TAG, p.authorId, uid, postId = postId))
    }

    // MARK: Likes

    /** Which of these posts `uid` has liked. */
    suspend fun liked(postIds: List<String>, uid: String): Set<String> = coroutineScope {
        postIds.map { id ->
            async { runCatching { posts.document(id).collection("likes").document(uid).get().await().exists() }.getOrDefault(false).let { if (it) id else null } }
        }.awaitAll().filterNotNull().toSet()
    }

    /** The like and the post's count change together, or not at all. */
    suspend fun setLike(on: Boolean, post: String, uid: String) {
        val p = posts.document(post)
        val like = p.collection("likes").document(uid)
        val batch = db.batch()
        if (on) {
            batch.set(like, mapOf("uid" to uid, "at" to FieldValue.serverTimestamp()))
            batch.update(p, "likeCount", FieldValue.increment(1))
        } else {
            batch.delete(like)
            batch.update(p, "likeCount", FieldValue.increment(-1))
        }
        batch.commit().await()
    }

    // MARK: Comments

    fun listenComments(post: String, onChange: (List<Comment>) -> Unit): ListenerRegistration =
        posts.document(post).collection("comments").orderBy("at").limitToLast(300)
            .addSnapshotListener { snap, _ -> onChange(snap?.documents.orEmpty().mapNotNull { it.fields()?.let(Codec::comment) }) }

    /** Comments, then lets the post's author know in their activity list. */
    suspend fun comment(text: String, post: Post, uid: String, role: Role) {
        val me = identity(uid, role) ?: throw needsProfile
        val body = text.trim().take(Comment.MAX_LENGTH)
        val p = posts.document(post.id)
        val ref = p.collection("comments").document()
        val batch = db.batch()
        batch.set(ref, mapOf("id" to ref.id, "from" to me.uid, "fromRole" to me.role.raw, "fromName" to me.name,
            "fromPhotoURL" to me.photoURL, "text" to body, "at" to FieldValue.serverTimestamp()))
        batch.update(p, "commentCount", FieldValue.increment(1))
        batch.commit().await()
        Connect.notify(ActivityKind.COMMENT, post.authorId, me, postId = post.id, ref = ref.id, text = body)
    }

    suspend fun deleteComment(c: Comment, post: String) {
        val p = posts.document(post)
        val batch = db.batch()
        batch.delete(p.collection("comments").document(c.id))
        batch.update(p, "commentCount", FieldValue.increment(-1))
        batch.commit().await()
        Connect.unnotify(Activity.docId(ActivityKind.COMMENT, c.from, "", ref = c.id))
    }

    // MARK: Follows

    suspend fun following(of: String) = run(db.collection("follows").whereEqualTo("follower", of).limit(500)).map(Codec::follow)
    suspend fun followers(of: String) = run(db.collection("follows").whereEqualTo("target", of).limit(500)).map(Codec::follow)

    suspend fun counts(of: String): Pair<Int, Int> {
        val follows = db.collection("follows")
        val a = follows.whereEqualTo("target", of).count().get(AggregateSource.SERVER).await().count.toInt()
        val b = follows.whereEqualTo("follower", of).count().get(AggregateSource.SERVER).await().count.toInt()
        return a to b
    }

    suspend fun follow(target: Identity, uid: String, role: Role) {
        val me = identity(uid, role) ?: throw MarketError("Set up your profile first (Profile tab), so people can see who's following them.")
        val id = Follow.docId(me.uid, target.uid)
        db.collection("follows").document(id).set(mapOf(
            "id" to id, "follower" to me.uid, "followerRole" to me.role.raw, "followerName" to me.name,
            "followerPhotoURL" to me.photoURL, "target" to target.uid, "targetRole" to target.role.raw,
            "targetName" to target.name.take(80), "targetPhotoURL" to target.photoURL.take(300),
            "at" to FieldValue.serverTimestamp(),
        )).await()
    }

    suspend fun unfollow(target: String, uid: String) {
        db.collection("follows").document(Follow.docId(uid, target)).delete().await()
    }

    // MARK: Reviews

    /** Average stars per profile, from the most recent reviews, for Discover's rating filter and sort.
     *  Loaded only when someone filters or sorts by rating. */
    suspend fun ratingsBySubject() = DiscoverFilter.ratingsBySubject(
        run(db.collection("reviews").orderBy("at", Query.Direction.DESCENDING).limit(1000)).map(Codec::review))

    suspend fun reviews(of: String) =
        run(db.collection("reviews").whereEqualTo("subject", of).orderBy("at", Query.Direction.DESCENDING).limit(50)).map(Codec::review)

    suspend fun review(booking: String, by: String): Review? = runCatching {
        db.collection("reviews").document(Review.docId(booking, by)).get().await().takeIf { it.exists() }?.fields()?.let(Codec::review)
    }.getOrNull()

    suspend fun leave(r: Review) {
        db.collection("reviews").document(r.id).set(mapOf(
            "id" to r.id, "bookingId" to r.bookingId, "reviewer" to r.reviewer, "reviewerRole" to r.reviewerRole.raw,
            "reviewerName" to r.reviewerName, "subject" to r.subject, "stars" to r.stars, "text" to r.text,
            "at" to FieldValue.serverTimestamp(),
        )).await()
        val me = runCatching { identity(r.reviewer, r.reviewerRole) }.getOrNull()
        Connect.notify(ActivityKind.REVIEW, r.subject, me, ref = r.bookingId, text = r.text, stars = r.stars)
    }

    // MARK: Venues (for artists' Discover tab)

    suspend fun venues() = run(db.collection("venues").whereEqualTo("published", true)
        .orderBy("updatedAt", Query.Direction.DESCENDING).limit(1000)).map(Codec::venue)

    // MARK: Labels (Discover's Labels tab)

    suspend fun labels() = run(db.collection("labels").whereEqualTo("published", true)
        .orderBy("updatedAt", Query.Direction.DESCENDING).limit(500)).map(Codec::label)

    // MARK: Deleting an account

    /** Removes everything this account posted or followed. Best effort: each step carries on if one fails. */
    suspend fun deleteEverything(uid: String) {
        runCatching { posts.whereEqualTo("authorId", uid).get().await() }.getOrNull()?.documents?.forEach { d ->
            val p = d.fields()?.let(Codec::post)
            runCatching { if (p != null) delete(p) else d.reference.delete().await() }
        }
        runCatching { posts.whereArrayContains("tagged", uid).get().await() }.getOrNull()?.documents?.forEach {
            runCatching { untag(it.id, uid) }
        }
        for (field in listOf("follower", "target")) {
            runCatching { db.collection("follows").whereEqualTo(field, uid).get().await() }.getOrNull()?.documents?.forEach {
                runCatching { it.reference.delete().await() }
            }
        }
        runCatching { db.collection("reviews").whereEqualTo("reviewer", uid).get().await() }.getOrNull()?.documents?.forEach {
            runCatching { it.reference.delete().await() }
        }
        // Comments and likes on other people's posts, with the post's count brought down too.
        for ((collection, field, counter) in listOf(Triple("comments", "from", "commentCount"), Triple("likes", "uid", "likeCount"))) {
            val snap = runCatching { db.collectionGroup(collection).whereEqualTo(field, uid).get().await() }.getOrNull() ?: continue
            for (d in snap.documents) {
                val batch = db.batch()
                batch.delete(d.reference)
                d.reference.parent.parent?.let { batch.update(it, counter, FieldValue.increment(-1)) }
                // The post may be gone already; then just the comment or like is deleted.
                if (runCatching { batch.commit().await() }.isFailure) runCatching { d.reference.delete().await() }
            }
        }
    }
}

/** The signed-in user's social state: how they appear, who they follow, what they've liked. */
object SocialModel {
    var me by mutableStateOf<Identity?>(null)
        private set
    var following by mutableStateOf(emptySet<String>())
        private set
    var liked by mutableStateOf(emptySet<String>())
        private set
    private var checked = mutableSetOf<String>()
    private var uid = ""
    private var role = Role.ARTIST

    fun start(uid: String, role: Role) {
        if (this.uid == uid) return
        stop()
        this.uid = uid
        this.role = role
        Backend.scope.launchCatching { refresh() }
    }

    fun stop() {
        uid = ""
        me = null
        following = emptySet()
        liked = emptySet()
        checked = mutableSetOf()
    }

    suspend fun refresh() {
        if (uid.isEmpty()) return
        me = runCatching { Social.identity(uid, role) }.getOrNull()
        runCatching { Social.following(uid) }.getOrNull()?.let { list -> following = list.map { it.target }.toSet() }
    }

    suspend fun loadLikes(posts: List<Post>) {
        if (uid.isEmpty()) return
        val new = posts.map { it.id }.filter { it !in checked }
        if (new.isEmpty()) return
        checked += new
        liked = liked + Social.liked(new, uid)
    }

    /** Likes or unlikes; returns true if it's now liked. Puts it back if the write fails. */
    suspend fun toggleLike(post: Post): Boolean {
        val on = post.id !in liked
        liked = if (on) liked + post.id else liked - post.id
        try {
            Social.setLike(on, post.id, uid)
        } catch (e: Exception) {
            liked = if (on) liked - post.id else liked + post.id
            throw e
        }
        if (on) {
            if (me == null) refresh()
            Connect.notify(ActivityKind.LIKE, post.authorId, me, postId = post.id)
        } else {
            Connect.unnotify(Activity.docId(ActivityKind.LIKE, uid, post.authorId, postId = post.id))
        }
        return on
    }

    /** Follows or unfollows; returns true if now following. */
    suspend fun toggleFollow(target: Identity): Boolean {
        if (target.uid in following) {
            Social.unfollow(target.uid, uid)
            following = following - target.uid
            Connect.unnotify(Activity.docId(ActivityKind.FOLLOW, uid, target.uid))
            return false
        }
        Social.follow(target, uid, role)
        following = following + target.uid
        if (me == null) refresh()
        Connect.notify(ActivityKind.FOLLOW, target.uid, me)
        return true
    }
}

/** One profile's followers, following, reviews, posts, tagged posts and events, for its page. */
class ProfileSocial(val uid: String) {
    var followers by mutableStateOf(0)
    var followingCount by mutableStateOf(0)
    var postCount by mutableStateOf(0)
    var reviews by mutableStateOf(emptyList<Review>())
    var posts by mutableStateOf(emptyList<Post>())
    var tagged by mutableStateOf(emptyList<Post>())
    var events by mutableStateOf(emptyList<EventListing>())
    var loaded by mutableStateOf(false)
    var tab by mutableStateOf(ProfileTab.POSTS)

    val rating get() = RatingSummary(reviews)

    suspend fun load(blocked: Set<String>) = coroutineScope {
        if (uid.isEmpty()) return@coroutineScope
        val counts = async { runCatching { Social.counts(uid) }.getOrNull() }
        val count = async { runCatching { Social.postCount(uid) }.getOrNull() }
        val reviewList = async { runCatching { Social.reviews(uid) }.getOrNull() }
        val postList = async { runCatching { Social.posts(uid) }.getOrNull() }
        val taggedList = async { runCatching { Social.postsTagging(uid) }.getOrNull() }
        val eventList = async { runCatching { Tickets.events(uid) }.getOrNull() }
        counts.await()?.let { (a, b) -> followers = a; followingCount = b }
        reviews = reviewList.await().orEmpty().filter { it.reviewer !in blocked }
        posts = ProfileGrid.visible(postList.await().orEmpty(), blocked)
        tagged = ProfileGrid.visible(taggedList.await().orEmpty(), blocked)
        events = eventList.await().orEmpty()
        postCount = maxOf(count.await() ?: 0, posts.size)
        loaded = true
    }

    fun added(p: Post) {
        posts = listOf(p) + posts
        postCount += 1
    }

    fun removed(id: String) {
        if (posts.any { it.id == id }) postCount = maxOf(0, postCount - 1)
        posts = posts.filter { it.id != id }
        tagged = tagged.filter { it.id != id }
    }
}

/** Runs `block`, ignoring failures (for best-effort background work). */
fun CoroutineScope.launchCatching(block: suspend () -> Unit) = launch { runCatching { block() } }

/** Firestore's "permission denied" etc. as a sentence for people. */
val Throwable.friendly: String
    get() = when (this) {
        is FirebaseFirestoreException -> if (code == FirebaseFirestoreException.Code.PERMISSION_DENIED)
            "Artist Sphere didn't allow that. If you just changed your profile, try again in a moment." else message ?: "Something went wrong."
        else -> message ?: "Something went wrong."
    }
