package com.loganscott.gigbook.logic

import java.time.Instant

// Posts, comments, follows and reviews. A port of GigBook/Logic/Social.swift: change both together.
//
//   posts/{id}                    Post       anyone signed in reads; only the author writes it
//   posts/{id}/likes/{uid}        { uid, at } one per person; the post's likeCount moves with it
//   posts/{id}/comments/{id}      Comment    the post's commentCount moves with it
//   follows/{follower}_{target}   Follow
//   reviews/{bookingId}_{uid}     Review     only after a booked gig's date has passed

/** How someone appears on posts, comments and follows: copied in like a byline. */
data class Identity(val uid: String, val role: Role, val name: String, val photoURL: String = "", val city: String = "") {
    val tag get() = PostTag(uid, role, name, photoURL)
}

val ArtistProfile.identity get() = Identity(id, Role.ARTIST, name, photoURL, city)
val VenueProfile.identity get() = Identity(id, Role.VENUE, name, photoURL, city)
val LabelProfile.identity get() = Identity(id, Role.LABEL, name, photoURL, city)

enum class PostKind(val raw: String, val label: String) {
    /** Anything: a clip, a photo, how last night went. */
    UPDATE("update", "Post"),
    /** A venue looking for an act on a date. */
    OPENING("opening", "Gig opening"),
    /** An artist with a free date. */
    AVAILABLE("available", "Open date");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: UPDATE

        /** Venues post openings; artists post open dates. Everyone can post updates (labels only those). */
        fun allowed(role: Role) = when (role) {
            Role.VENUE -> listOf(UPDATE, OPENING)
            Role.ARTIST -> listOf(UPDATE, AVAILABLE)
            Role.LABEL, Role.FAN -> listOf(UPDATE)
        }
    }
}

/** Where a post happened, picked on the map (no GPS: the poster chooses the place). */
data class PostPlace(
    val name: String = "", val address: String = "", val city: String = "",
    val latitude: Double = 0.0, val longitude: Double = 0.0,
) {
    val isValid
        get() = name.trimmed.isNotEmpty() && latitude.isFinite() && longitude.isFinite() &&
            latitude in -90.0..90.0 && longitude in -180.0..180.0 && !(latitude == 0.0 && longitude == 0.0)

    /** "Flash · Washington", for the line under the poster's name. */
    val label: String
        get() {
            val c = city.trimmed
            return if (c.isEmpty() || name.searchKey.contains(c.searchKey)) name else "$name · $c"
        }

    fun prepared(): PostPlace? = if (!isValid) null
    else PostPlace(name.clipped(120), address.clipped(300), city.clipped(80), latitude, longitude)

    /** Google Maps on this place (the app or the website; no API key). */
    val mapsURL get() = "https://www.google.com/maps/search/?api=1&query=$latitude,$longitude"

    companion object {
        fun of(v: VenueProfile): PostPlace? {
            val lat = v.latitude ?: return null
            val lon = v.longitude ?: return null
            return PostPlace(v.name, v.address, v.city, lat, lon).takeIf { it.isValid }
        }
    }
}

/** Someone tagged in a post. Their name and photo are copied in, like a byline. */
data class PostTag(val uid: String, val role: Role, val name: String, val photoURL: String = "")

data class Post(
    val id: String = "",
    val authorId: String = "",
    val authorRole: Role = Role.ARTIST,
    val authorName: String = "",
    val authorPhotoURL: String = "",
    val authorCity: String = "",
    val kind: PostKind = PostKind.UPDATE,
    val text: String = "",
    val link: String = "",
    /** The only picture on older posts. New posts copy the first picture here too. */
    val photoURL: String = "",
    val media: List<PortfolioItem>? = null,
    val place: PostPlace? = null,
    val tags: List<PostTag>? = null,
    val tagged: List<String>? = null,
    val genres: List<String> = emptyList(),
    val gigDate: Instant? = null,
    /** What the venue pays (openings) or what the artist asks (open dates); 0 means "ask". */
    val pay: Double = 0.0,
    val setMinutes: Int = 0,
    val likeCount: Int = 0,
    val commentCount: Int = 0,
    val createdAt: Instant = Instant.now(),
) {
    companion object {
        const val MAX_TEXT = 1000
        const val MAX_MEDIA = 10
        const val MAX_TAGS = 10
        const val MEDIA_FOLDER = "posts"
    }

    val isDated get() = kind != PostKind.UPDATE

    val mediaItems: List<PortfolioItem>
        get() = if (!media.isNullOrEmpty()) media
        else if (photoURL.isEmpty()) emptyList()
        else listOf(PortfolioItem(id = "${id}_photo", kind = PortfolioItem.Kind.PHOTO, url = photoURL))

    val tagList get() = tags ?: emptyList()

    fun isTagged(uid: String) = (tagged ?: emptyList()).contains(uid)

    /** What has to be fixed before posting. `hasPhoto`: media picked but not uploaded yet. */
    fun problems(hasPhoto: Boolean = false, now: Instant = Instant.now()): List<String> = buildList {
        if (kind !in PostKind.allowed(authorRole)) {
            add(when (authorRole) {
                Role.VENUE -> "Venues post gig openings, not open dates."
                Role.ARTIST -> "Artists post open dates, not gig openings."
                Role.LABEL, Role.FAN -> "Labels post updates, not gig openings or open dates."
            })
        }
        if (kind == PostKind.UPDATE && text.trimmed.isEmpty() && link.trimmed.isEmpty() && mediaItems.isEmpty() && !hasPhoto) {
            add("Write something, or add a link, a photo or a video.")
        }
        if (tagList.size > MAX_TAGS) add("You can tag up to $MAX_TAGS people.")
        if (link.trimmed.isNotEmpty() && Links.url(link) == null) add("That link doesn't look right.")
        if (isDated) {
            val d = gigDate
            if (d == null) add("Pick the date.") else if (d <= now) add("Pick a date that hasn't happened yet.")
        }
        if (pay < 0) add("Pay can't be negative.")
    }

    /** Trimmed and clipped to what the database rules allow. Counts start at zero. */
    fun prepared(): Post {
        val m = Portfolio.prepared(media ?: emptyList(), MAX_MEDIA, captions = false)
        var photo = photoURL.clipped(300)
        val first = m?.firstOrNull()?.previewURL
        if (photo.isEmpty() && first != null && first.length <= 300) photo = first
        // Each person once, never the author, and the ID list matching the tags.
        val seen = mutableSetOf(authorId)
        val people = tagList.filter { it.uid.isNotEmpty() && it.name.trimmed.isNotEmpty() && seen.add(it.uid) }
            .take(MAX_TAGS).map { PostTag(it.uid, it.role, it.name.clipped(80), it.photoURL.clipped(300)) }
        val base = copy(
            text = text.clipped(MAX_TEXT),
            link = if (link.trimmed.isEmpty()) "" else (Links.url(link) ?: "").clipped(300),
            authorName = authorName.clipped(80), authorCity = authorCity.clipped(80),
            authorPhotoURL = authorPhotoURL.clipped(300), media = m, photoURL = photo, place = place?.prepared(),
            tags = people.ifEmpty { null }, tagged = people.map { it.uid }.ifEmpty { null },
            genres = genres.take(8), likeCount = 0, commentCount = 0,
        )
        return if (isDated) base.copy(pay = pay.coerceIn(0.0, 999_999.0), setMinutes = setMinutes.coerceIn(0, 24 * 60))
        else base.copy(gigDate = null, pay = 0.0, setMinutes = 0, genres = emptyList())
    }

    /** Openings and open dates drop out of the feed once the date has passed. */
    fun isCurrent(now: Instant = Instant.now()) = !isDated || (gigDate ?: Instant.MIN) > now
}

data class Comment(
    val id: String = "", val from: String, val fromRole: Role, val fromName: String,
    val fromPhotoURL: String = "", val text: String, val at: Instant = Instant.now(),
) {
    companion object {
        const val MAX_LENGTH = 500
    }
}

data class Follow(
    val id: String = "", val follower: String, val followerRole: Role, val followerName: String,
    val followerPhotoURL: String = "", val target: String, val targetRole: Role, val targetName: String,
    val targetPhotoURL: String = "", val at: Instant = Instant.now(),
) {
    companion object {
        /** One document per pair, so following twice is impossible. */
        fun docId(follower: String, target: String) = "${follower}_$target"
    }
}

/** A star rating one side of a booked gig leaves the other, after the gig. */
data class Review(
    val id: String = "", val bookingId: String, val reviewer: String, val reviewerRole: Role,
    val reviewerName: String, val subject: String, val stars: Int, val text: String = "",
    val at: Instant = Instant.now(),
) {
    companion object {
        fun docId(booking: String, reviewer: String) = "${booking}_$reviewer"

        /** The review `me` would leave on this booking: the other side is the subject. */
        fun make(b: Booking, me: String, stars: Int, text: String): Review? {
            if (me != b.venueId && me != b.artistId) return null
            val venue = me == b.venueId
            return Review(
                docId(b.id, me), b.id, me, if (venue) b.booker else Role.ARTIST,
                if (venue) b.venueName else b.artistName, b.otherParty(me), stars.coerceIn(1, 5), text.clipped(1000),
            )
        }
    }
}

object ReviewRules {
    /** Either side can rate the other once a booked gig's date has passed. */
    fun canReview(b: Booking, me: String, now: Instant = Instant.now()) =
        b.status == BookingStatus.ACCEPTED && b.date < now && (me == b.venueId || me == b.artistId)
}

class RatingSummary(reviews: List<Review>) {
    private val stars = reviews.map { it.stars }.filter { it in 1..5 }
    val count = stars.size
    val average = if (stars.isEmpty()) 0.0 else stars.sum().toDouble() / stars.size

    /** "4.7" or "–". */
    val short get() = if (count == 0) "–" else "%.1f".format(average)
}

/**
 * Proof that an artist draws, or that a venue books: gigs actually played through Artist Sphere and
 * how many of the other side came back for more. Built from public reviews, since each one is tied
 * to a real booking and bookings themselves are private to the two sides.
 * `subjectRole`: the role of the profile being shown. Only reviews from the other side count.
 */
class TrackRecord(reviews: List<Review>, private val subjectRole: Role) {
    private val byPartner = reviews
        .filter { it.reviewerRole != subjectRole && it.reviewerRole != Role.FAN && it.bookingId.isNotEmpty() }
        .groupBy({ it.reviewer }, { it.bookingId })
        .mapValues { it.value.toSet() }

    /** Booked gigs the other side reviewed. */
    val gigs = byPartner.values.sumOf { it.size }
    /** Different venues (or artists, on a venue's page) behind those gigs. */
    val partners = byPartner.size
    /** Partners who booked more than once. */
    val repeatPartners = byPartner.values.count { it.size > 1 }

    /** "12 gigs on Artist Sphere · 3 venues rebooked", or "" when there's nothing to show yet. */
    val label: String get() {
        if (gigs == 0) return ""
        val parts = mutableListOf(if (gigs == 1) "1 gig on Artist Sphere" else "$gigs gigs on Artist Sphere")
        if (repeatPartners > 0) {
            // On an artist's page the partners are venues (or labels); on a venue's or label's, artists.
            val who = if (subjectRole == Role.ARTIST) "venue" else "artist"
            parts += if (repeatPartners == 1) "1 $who rebooked" else "$repeatPartners ${who}s rebooked"
        }
        return parts.joinToString(" · ")
    }
}

enum class FeedScope {
    FOLLOWING, EVERYONE, GIGS;

    fun label(role: Role) = when (this) {
        FOLLOWING -> "Following"
        EVERYONE -> "Everyone"
        GIGS -> if (role == Role.ARTIST) "Gig openings" else "Open dates"
    }

    companion object {
        /** The gigs filter shows what the other side posts: openings to artists, open dates to venues. */
        fun gigKind(role: Role) = if (role == Role.ARTIST) PostKind.OPENING else PostKind.AVAILABLE
    }
}

object Feed {
    /** Leaves out blocked people and openings or open dates that have passed. */
    fun visible(posts: List<Post>, blocked: Set<String>, now: Instant = Instant.now()) =
        posts.filter { it.authorId !in blocked && it.isCurrent(now) }

    /** Firestore's `in` filter takes at most 30 values. */
    fun chunks(ids: List<String>, size: Int = 30) = ids.chunked(size)

    /** Joins the pages of several queries: newest first, each post once. */
    fun merge(pages: List<List<Post>>, limit: Int = 60): List<Post> {
        val seen = mutableSetOf<String>()
        return pages.flatten().filter { seen.add(it.id) }.sortedByDescending { it.createdAt }.take(limit)
    }

    /** Gig openings and open dates: ones in my city first, then the soonest. */
    fun gigsFirst(posts: List<Post>, city: String): List<Post> {
        val key = city.searchKey
        return posts.sortedWith { x, y ->
            val xl = key.isNotEmpty() && x.authorCity.searchKey.contains(key)
            val yl = key.isNotEmpty() && y.authorCity.searchKey.contains(key)
            if (xl != yl) (if (xl) -1 else 1) else (x.gigDate ?: Instant.MAX).compareTo(y.gigDate ?: Instant.MAX)
        }
    }
}

/** Finding people to tag in a post: published artists and venues whose name matches. */
object Tagging {
    fun candidates(
        artists: List<ArtistProfile>, venues: List<VenueProfile>, text: String, me: String,
        blocked: Set<String>, limit: Int = 50, labels: List<LabelProfile> = emptyList(),
    ): List<PostTag> {
        val words = text.searchKey.split(" ").filter { it.isNotEmpty() }
        val people = artists.filter { it.published }.map { it.identity.tag } + venues.filter { it.published }.map { it.identity.tag } +
            labels.filter { it.published }.map { it.identity.tag }
        val seen = mutableSetOf<String>()
        val hits = people.filter { t ->
            if (t.uid == me || t.uid in blocked || t.name.trimmed.isEmpty() || !seen.add(t.uid)) return@filter false
            val name = t.name.searchKey
            words.all { name.contains(it) }
        }
        // Names that start with what was typed come first, then A to Z.
        val first = words.firstOrNull() ?: ""
        return hits.sortedWith { x, y ->
            val xs = first.isNotEmpty() && x.name.searchKey.startsWith(first)
            val ys = first.isNotEmpty() && y.name.searchKey.startsWith(first)
            if (xs != ys) (if (xs) -1 else 1) else x.name.searchKey.compareTo(y.name.searchKey)
        }.take(limit)
    }

    /** Adds or removes someone; null when the post already has the most tags allowed. */
    fun toggle(t: PostTag, tags: List<PostTag>): List<PostTag>? {
        if (tags.any { it.uid == t.uid }) return tags.filter { it.uid != t.uid }
        if (tags.size >= Post.MAX_TAGS) return null
        return tags + t
    }
}

/** The tabs under a profile's header, in the order shown. Posts is the tab a profile opens on. */
enum class ProfileTab(val label: String) {
    ABOUT("About"), POSTS("Posts"), EVENTS("Events"), SERVICES("Services"), REVIEWS("Reviews"), TAGGED("Tagged");

    companion object {
        /**
         * The tabs a profile shows. Services and prices live inside the Events tab (under the
         * tickets), so there's no separate Services tab.
         */
        @Suppress("UNUSED_PARAMETER")
        fun shown(hasServices: Boolean) = entries.filter { it != SERVICES }
    }
}

object ProfileGrid {
    /** What a profile shows in its Posts or Tagged grid: nothing by blocked people, newest first. */
    fun visible(posts: List<Post>, blocked: Set<String>): List<Post> {
        val seen = mutableSetOf<String>()
        return posts.filter { it.authorId !in blocked && seen.add(it.id) }.sortedByDescending { it.createdAt }
    }
}
