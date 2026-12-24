package com.loganscott.gigbook.logic

import java.net.URI
import java.text.Normalizer
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import java.util.UUID

// The artist/venue marketplace: profiles, booking requests and the rules for them. A port of
// GigBook/Logic/Market.swift (the iPhone app): change both together. Plain Kotlin, so the unit
// tests run it on the computer; the Firebase code is in data/.
//
// Firestore layout (see firebase/firestore.rules, which enforces the same rules as BookingRules):
//   users/{uid}            { role, blocked[], createdAt }          private to the owner
//   artists/{uid}          ArtistProfile                            public once published
//   venues/{uid}           VenueProfile                             public once published
//   bookings/{id}          Booking                                  the venue and the artist only
//   bookings/{id}/messages Message
//   reports/{id}           Report                                   write-only; reviewed in the console

/**
 * Each account is one of these, chosen at sign-up and never changed. Artists and venues have public
 * profiles and do business together; fans browse artists and venues near them and buy tickets (no
 * public profile, so they don't post, comment, follow or message).
 */
enum class Role(val raw: String) {
    ARTIST("artist"), VENUE("venue"), FAN("fan");

    val label get() = when (this) { ARTIST -> "Artist"; VENUE -> "Venue"; FAN -> "Fan" }

    /** Has a public profile (artists/{uid} or venues/{uid}) and can post, comment, follow and message. */
    val hasProfile get() = this != FAN

    /** Where the public profile lives, for artists and venues. */
    val profileCollection get() = when (this) { ARTIST -> "artists"; VENUE -> "venues"; FAN -> null }

    companion object {
        fun of(s: Any?): Role? = entries.firstOrNull { it.raw == s }
    }
}

/** A group of related genres; the first one is the broad genre ("House" for Deep house, Tech house...). */
data class GenreFamily(val name: String, val genres: List<String>)

/** Every genre, grouped (the list itself is GenreList.kt, made by tools/genres.py). */
object Genres {
    val families get() = GENRE_FAMILIES
    val all: List<String> by lazy { GENRE_FAMILIES.flatMap { it.genres } }

    /** What a genre filter should match: a group's broad genre finds every genre in the group. */
    fun matching(genre: String): List<String> = GENRE_FAMILIES.firstOrNull { it.genres.first() == genre }?.genres ?: listOf(genre)
}

/** What an artist account does: performers, plus the crew and staff venues pay for a night.
 *  Keep in step with the iPhone Market.swift, the web market.ts and firebase/firestore.rules. */
enum class ArtistKind(val raw: String, val label: String, val isPerformer: Boolean) {
    DJ("dj", "DJ", true), BAND("band", "Band", true), SOLO("solo", "Solo artist", true), DUO("duo", "Duo", true),
    MC("mc", "MC", true), PRODUCER("producer", "Producer", true), DANCER("dancer", "Dancer", true),
    COMEDIAN("comedian", "Comedian", true), VARIETY("variety", "Variety act (magic, fire, aerial)", true),
    PHOTOGRAPHER("photographer", "Photographer", false), VIDEOGRAPHER("videographer", "Videographer / camera", false),
    AUDIO("audio", "Audio engineer", false), LIGHTING("lighting", "Lighting technician", false),
    VISUALS("visuals", "Visuals / VJ", false), STAGEHAND("stagehand", "Stage crew / builder", false),
    BARTENDER("bartender", "Bartender", false), SERVER("server", "Server / bottle service", false),
    HOSTESS("hostess", "Host / hostess", false), SECURITY("security", "Security", false),
    PROMOTER("promoter", "Promoter", false), OTHER("other", "Other", false);

    companion object {
        /** Unknown values (a kind added in a later version) read as Other. */
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: if (s == null) DJ else OTHER
    }
}

enum class VenueKind(val raw: String, val label: String) {
    BAR("bar", "Bar"), CLUB("club", "Club"), RESTAURANT("restaurant", "Restaurant"),
    BREWERY("brewery", "Brewery / winery"), THEATER("theater", "Theater / concert hall"),
    EVENT_SPACE("eventSpace", "Event space"), HOTEL("hotel", "Hotel"),
    PRIVATE_EVENTS("privateEvents", "Private events"), OTHER("other", "Other");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: BAR
    }
}

/** Something an artist offers, with a starting price: "DJ set, 2 h, $300". */
data class Service(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val name: String = "",
    val minutes: Int = 60,
    /** Starting price; 0 means "ask". */
    val price: Double = 0.0,
    val details: String = "",
)

/** A photo or short video, on a profile or a post. Files are in Cloud Storage (Portfolio.path). */
data class PortfolioItem(
    val id: String = Portfolio.newId(),
    val kind: Kind = Kind.PHOTO,
    val url: String = "",
    /** A still from the video, for the thumbnail. Empty for photos. */
    val thumbURL: String = "",
    val caption: String = "",
    val seconds: Int = 0,
) {
    enum class Kind(val raw: String) { PHOTO("photo"), VIDEO("video") }

    val previewURL get() = if (kind == Kind.VIDEO && thumbURL.isNotEmpty()) thumbURL else url
}

object Portfolio {
    const val MAX_ITEMS = 12
    const val MAX_VIDEO_SECONDS = 60
    /** After shrinking to 720p a minute is usually 20-40 MB. storage.rules allows up to 50 MB. */
    const val MAX_VIDEO_BYTES = 50L * 1024 * 1024
    const val CAPTION_LENGTH = 140
    const val FOLDER = "portfolio"

    /** Letters and digits only, as storage.rules requires for file names. */
    fun newId() = UUID.randomUUID().toString().replace("-", "").lowercase()

    fun path(uid: String, item: PortfolioItem, folder: String = FOLDER) =
        "$folder/$uid/${item.id}.${if (item.kind == PortfolioItem.Kind.VIDEO) "mp4" else "jpg"}"

    fun thumbPath(uid: String, item: PortfolioItem, folder: String = FOLDER) = "$folder/$uid/${item.id}_thumb.jpg"

    /** Items in `old` that aren't in `kept`: their files can be deleted once the profile is saved. */
    fun removed(old: List<PortfolioItem>, kept: List<PortfolioItem>): List<PortfolioItem> {
        val ids = kept.map { it.id }.toSet()
        val seen = mutableSetOf<String>()
        return old.filter { it.id !in ids && seen.add(it.id) }
    }

    /** Clipped to what the database rules allow; null (not saved at all) when empty. */
    fun prepared(work: List<PortfolioItem>, limit: Int = MAX_ITEMS, captions: Boolean = true): List<PortfolioItem>? {
        val items = work.filter { it.url.isNotEmpty() }.take(limit).map { w ->
            w.copy(
                caption = if (captions) w.caption.clipped(CAPTION_LENGTH) else "",
                seconds = if (w.kind == PortfolioItem.Kind.VIDEO) w.seconds.coerceIn(0, MAX_VIDEO_SECONDS) else 0,
                thumbURL = if (w.kind == PortfolioItem.Kind.PHOTO) "" else w.thumbURL,
            )
        }
        return items.ifEmpty { null }
    }

    /** Why a video can't be added, or null if it's fine. */
    fun videoProblem(seconds: Double): String? {
        if (!seconds.isFinite() || seconds <= 0) return "That video couldn't be read."
        if (seconds > MAX_VIDEO_SECONDS + 0.5) {
            return "Videos can be up to $MAX_VIDEO_SECONDS seconds, and that one is ${durationLabel(Math.round(seconds).toInt())}. Trim it in your gallery and add it again."
        }
        return null
    }

    /** 0:42, 1:00 */
    fun durationLabel(seconds: Int): String {
        val s = maxOf(0, seconds)
        return "${s / 60}:${"%02d".format(s % 60)}"
    }
}

data class ArtistProfile(
    val id: String = "",
    val name: String = "",
    val kind: ArtistKind = ArtistKind.DJ,
    val bio: String = "",
    val city: String = "",
    val genres: List<String> = emptyList(),
    val services: List<Service> = emptyList(),
    val photoURL: String = "",
    val portfolio: List<PortfolioItem>? = null,
    val instagram: String = "",
    val soundcloud: String = "",
    val spotify: String = "",
    val youtube: String = "",
    val website: String = "",
    val minPrice: Double = 0.0,
    val published: Boolean = true,
    val updatedAt: Instant = Instant.now(),
) {
    val work get() = portfolio ?: emptyList()

    val problems: List<String>
        get() = buildList {
            if (name.trimmed.isEmpty()) add(if (kind.isPerformer) "Add your artist or band name." else "Add your name or business name.")
            if (city.trimmed.isEmpty()) add("Add the city you're based in.")
            if (kind.isPerformer && genres.isEmpty()) add("Pick at least one genre.")
            if (services.isEmpty()) add(
                if (kind.isPerformer) "Add at least one service, like \"DJ set, 2 hours\"."
                else "Add at least one service, like \"Event photos, 3 hours\"."
            )
            if (services.any { it.name.trimmed.isEmpty() }) add("Every service needs a name.")
            if (services.any { it.price < 0 }) add("Prices can't be negative.")
        }

    /** Trimmed and clipped to the sizes the database rules allow, with `minPrice` filled in. */
    fun prepared(uid: String): ArtistProfile {
        val s = services.take(20).map {
            it.copy(name = it.name.clipped(80), details = it.details.clipped(500), minutes = it.minutes.coerceIn(0, 24 * 60))
        }
        return copy(
            id = uid, name = name.clipped(80), bio = bio.clipped(2000), city = city.clipped(80), genres = genres.take(8),
            services = s, instagram = instagram.clipped(300), soundcloud = soundcloud.clipped(300),
            spotify = spotify.clipped(300), youtube = youtube.clipped(300), website = website.clipped(300),
            photoURL = photoURL.clipped(300), minPrice = s.map { it.price }.filter { it > 0 }.minOrNull() ?: 0.0,
            portfolio = Portfolio.prepared(work),
        )
    }
}

data class VenueProfile(
    val id: String = "",
    val name: String = "",
    val kind: VenueKind = VenueKind.BAR,
    val about: String = "",
    val address: String = "",
    val city: String = "",
    val latitude: Double? = null,
    val longitude: Double? = null,
    val capacity: Int = 0,
    val genres: List<String> = emptyList(),
    val stage: String = "",
    val soundSystem: String = "",
    val backline: String = "",
    val hours: String = "",
    /** What the venue usually pays, in their own words ("$200-400 + bar tab"). */
    val typicalPay: String = "",
    val photoURL: String = "",
    val portfolio: List<PortfolioItem>? = null,
    val contactName: String = "",
    val phone: String = "",
    val email: String = "",
    val website: String = "",
    val instagram: String = "",
    val published: Boolean = true,
    val updatedAt: Instant = Instant.now(),
    /** A page we made from public listings before the venue joined. Nobody can sign in to it until the
     *  venue claims it at artistsphere.app/claim (functions/claim.js clears this); requests and messages
     *  to it are off until then. Read only: Codec.venueMap never writes it. */
    val unclaimed: Boolean = false,
    /** An unclaimed page's Google place, found once by the placeDetails function and kept on the page
     *  (with Google's spot for its pin). Read only. */
    val googlePlaceId: String? = null,
) {
    val work get() = portfolio ?: emptyList()

    val problems: List<String>
        get() = buildList {
            if (name.trimmed.isEmpty()) add("Add the venue's name.")
            if (address.trimmed.isEmpty()) add("Add the address (search Google Maps).")
            if (city.trimmed.isEmpty()) add("Add the city.")
            if (phone.trimmed.isEmpty() && email.trimmed.isEmpty()) add("Add a phone number or email so artists can reach you.")
            if (capacity < 0) add("Capacity can't be negative.")
        }

    fun prepared(uid: String) = copy(
        id = uid, name = name.clipped(80), city = city.clipped(80), contactName = contactName.clipped(80),
        phone = phone.clipped(80), hours = hours.clipped(80), typicalPay = typicalPay.clipped(80),
        address = address.clipped(300), email = email.clipped(300), website = website.clipped(300),
        instagram = instagram.clipped(300), photoURL = photoURL.clipped(300), stage = stage.clipped(1000),
        soundSystem = soundSystem.clipped(1000), backline = backline.clipped(1000), about = about.clipped(2000),
        genres = genres.take(8), capacity = capacity.coerceIn(0, 1_000_000), portfolio = Portfolio.prepared(work),
    )
}

enum class BookingStatus(val raw: String, val label: String) {
    PENDING("pending", "Requested"), COUNTERED("countered", "Counter offer"), ACCEPTED("accepted", "Booked"),
    DECLINED("declined", "Declined"), CANCELLED("cancelled", "Cancelled");

    /** Still being worked out: someone has to answer. */
    val isOpen get() = this == PENDING || this == COUNTERED

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: PENDING
    }
}

/** A booking between a venue and an artist. The venue's details are copied in for the gig tracker. */
data class Booking(
    val id: String = "",
    val venueId: String,
    val artistId: String,
    val venueName: String,
    val artistName: String,
    val venueAddress: String = "",
    val venueLatitude: Double? = null,
    val venueLongitude: Double? = null,
    val venueContactName: String = "",
    val venuePhone: String = "",
    val venueEmail: String = "",
    val serviceName: String = "",
    /** When the set starts. */
    val date: Instant,
    val loadIn: Instant? = null,
    val setMinutes: Int = 0,
    val offer: Double = 0.0,
    val status: BookingStatus = BookingStatus.PENDING,
    /** Who made the latest offer or change; the other side is the one who answers. */
    val lastBy: String,
    val createdAt: Instant = Instant.now(),
    val updatedAt: Instant = Instant.now(),
) {
    fun otherParty(me: String) = if (me == venueId) artistId else venueId
    fun otherName(me: String) = if (me == venueId) artistName else venueName

    /** Needs my answer. */
    fun waitingOn(me: String) = status.isOpen && lastBy != me && (me == venueId || me == artistId)
}

data class Message(val id: String = "", val from: String, val text: String, val at: Instant = Instant.now()) {
    companion object {
        const val MAX_LENGTH = 2000
    }
}

enum class BookingAction(val label: String) {
    ACCEPT("Accept"), COUNTER("Counter offer"), DECLINE("Decline"), CANCEL("Cancel booking")
}

/** Who can do what to a booking. firebase/firestore.rules checks the same thing on the server. */
object BookingRules {
    fun actions(b: Booking, me: String, now: Instant = Instant.now()): List<BookingAction> {
        if (me != b.venueId && me != b.artistId) return emptyList()
        return when (b.status) {
            // The side that made the last offer can only withdraw it; the other side answers.
            BookingStatus.PENDING, BookingStatus.COUNTERED ->
                if (b.lastBy == me) listOf(BookingAction.CANCEL)
                else listOf(BookingAction.ACCEPT, BookingAction.COUNTER, BookingAction.DECLINE)
            BookingStatus.ACCEPTED -> if (b.date > now) listOf(BookingAction.CANCEL) else emptyList()
            BookingStatus.DECLINED, BookingStatus.CANCELLED -> emptyList()
        }
    }

    /**
     * The button for `a`, worded for who's pressing it. Artists accept gigs; a venue doesn't
     * "accept" anything, it books the artist who pitched it, or agrees to the artist's counter
     * price. `price` is `b.offer` formatted as money.
     */
    fun label(a: BookingAction, b: Booking, me: String, price: String): String {
        if (a != BookingAction.ACCEPT || me != b.venueId) return a.label
        return if (b.status == BookingStatus.COUNTERED) "Agree to $price" else "Book ${b.artistName}"
    }

    fun statusAfter(action: BookingAction) = when (action) {
        BookingAction.ACCEPT -> BookingStatus.ACCEPTED
        BookingAction.COUNTER -> BookingStatus.COUNTERED
        BookingAction.DECLINE -> BookingStatus.DECLINED
        BookingAction.CANCEL -> BookingStatus.CANCELLED
    }
}

private fun <T> List<T>.byCityThenNewest(cityKey: String, city: (T) -> String, updated: (T) -> Instant) =
    sortedWith { x, y ->
        val xl = cityKey.isNotEmpty() && city(x).searchKey.contains(cityKey)
        val yl = cityKey.isNotEmpty() && city(y).searchKey.contains(cityKey)
        if (xl != yl) (if (xl) -1 else 1) else updated(y).compareTo(updated(x))
    }

/** Venue-side search, done on the results of the Firestore query (published, optional genre). */
object ArtistSearch {
    fun filter(
        artists: List<ArtistProfile>, text: String = "", city: String = "", maxPrice: Double? = null,
        kind: ArtistKind? = null, blocked: Set<String> = emptySet(),
    ): List<ArtistProfile> {
        val words = text.searchKey.split(" ").filter { it.isNotEmpty() }
        val hits = artists.filter { a ->
            if (!a.published || a.id in blocked) return@filter false
            if (kind != null && a.kind != kind) return@filter false
            if (maxPrice != null && maxPrice > 0 && a.minPrice > maxPrice) return@filter false
            val hay = (listOf(a.name, a.bio, a.city, a.kind.label) + a.genres + a.services.map { it.name })
                .joinToString(" ").searchKey
            words.all { hay.contains(it) }
        }
        // Artists in the venue's city first, then the most recently updated.
        return hits.byCityThenNewest(city.searchKey, { it.city }, { it.updatedAt })
    }
}

/** Artist-side venue search, done on the published venues. */
object VenueSearch {
    fun filter(
        venues: List<VenueProfile>, text: String = "", city: String = "", kind: VenueKind? = null,
        blocked: Set<String> = emptySet(),
    ): List<VenueProfile> {
        val words = text.searchKey.split(" ").filter { it.isNotEmpty() }
        val hits = venues.filter { v ->
            if (!v.published || v.id in blocked) return@filter false
            if (kind != null && v.kind != kind) return@filter false
            val hay = (listOf(v.name, v.about, v.city, v.address, v.kind.label) + v.genres).joinToString(" ").searchKey
            words.all { hay.contains(it) }
        }
        return hits.byCityThenNewest(city.searchKey, { it.city }, { it.updatedAt })
    }
}

/** What goes into the artist's gig tracker when a booking is accepted. */
data class GigImport(
    val bookingId: String, val date: Instant, val venue: String, val address: String,
    val latitude: Double?, val longitude: Double?, val pay: Double, val loadIn: Instant?,
    val setMinutes: Int, val contactName: String, val contactPhone: String, val contactEmail: String,
    val notes: String,
) {
    constructor(b: Booking) : this(
        b.id, b.date, b.venueName, b.venueAddress, b.venueLatitude, b.venueLongitude, b.offer, b.loadIn,
        b.setMinutes, b.venueContactName, b.venuePhone, b.venueEmail,
        if (b.serviceName.isEmpty()) "Booked through Artist Sphere." else "Booked through Artist Sphere: ${b.serviceName}.",
    )
}

/**
 * The gig agreement: everything both sides agreed to, written out so it can be read, saved and
 * shared. It states only what the app actually holds and enforces; it invents no extra terms.
 */
object GigAgreement {
    /** What the venue provides, from its profile. */
    data class Room(val stage: String = "", val soundSystem: String = "", val backline: String = "", val capacity: Int = 0) {
        constructor(v: VenueProfile) : this(v.stage, v.soundSystem, v.backline, v.capacity)

        /** Label and value pairs, empty ones left out. */
        val lines: List<Pair<String, String>> get() {
            val out = listOf("Stage" to stage, "Sound" to soundSystem, "Backline" to backline)
                .map { it.first to it.second.trim() }.filter { it.second.isNotEmpty() }.toMutableList()
            if (capacity > 0) out += "Capacity" to "$capacity"
            return out
        }
    }

    /** Plain text for sharing or printing. `money` formats the pay. */
    fun text(b: Booking, room: Room?, money: (Double) -> String, zone: ZoneId = ZoneId.systemDefault(),
             locale: Locale = Locale.getDefault()): String {
        val day = DateTimeFormatter.ofPattern("EEEE, MMMM d, yyyy", locale).withZone(zone)
        val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).withZone(zone)
        fun t(i: Instant) = time.format(i)

        val lines = mutableListOf("GIG AGREEMENT", "${b.artistName} at ${b.venueName}", "")
        lines += "Date: ${day.format(b.date)}"
        if (b.venueAddress.isNotBlank()) lines += "Where: ${b.venueAddress.trim()}"
        b.loadIn?.let { lines += "Load-in: ${t(it)}" }
        lines += if (b.setMinutes > 0) {
            "Set: ${t(b.date)}-${t(b.date.plusSeconds(b.setMinutes * 60L))} (${GigPlan.setLength(b.setMinutes)})"
        } else {
            "Set starts: ${t(b.date)}"
        }
        if (b.serviceName.isNotBlank()) lines += "Service: ${b.serviceName.trim()}"
        lines += "Pay: ${money(b.offer)}, paid by ${b.venueName} through Artist Sphere. ${b.artistName} keeps the full amount; the venue covers the service fee."
        if (room != null && room.lines.isNotEmpty()) {
            lines += listOf("", "The venue provides")
            lines += room.lines.map { "${it.first}: ${it.second}" }
        }
        val contact = listOf(b.venueContactName, b.venuePhone, b.venueEmail).map { it.trim() }.filter { it.isNotEmpty() }
        if (contact.isNotEmpty()) lines += listOf("", "Venue contact: " + contact.joinToString(" · "))
        lines += listOf(
            "", "Changes: only by a counter offer in Artist Sphere that the other side agrees to.",
            "Cancelling: either side can cancel in Artist Sphere before the show, and says why in a message.",
            "", "Status: ${b.status.label}, last updated ${day.format(b.updatedAt)}.",
        )
        return lines.joinToString("\n").replace(' ', ' ')
    }
}

object Links {
    /** A web link from what someone typed: a full URL, a bare domain, or (for social sites) a handle. */
    fun url(s: String, handleBase: String? = null): String? {
        var t = s.trim()
        if (t.isEmpty() || t.any { it.isWhitespace() }) return null
        if (handleBase != null && !t.contains("/") && (!t.contains(".") || t.startsWith("@"))) {
            t = handleBase + t.trim('@')
        }
        if (!t.lowercase().startsWith("http://") && !t.lowercase().startsWith("https://")) t = "https://$t"
        val host = runCatching { URI(t).host }.getOrNull() ?: return null
        return if (host.contains(".")) t else null
    }

    fun instagram(s: String) = url(s, "https://instagram.com/")
}

val String.trimmed get() = trim()

fun String.clipped(n: Int) = trim().take(n)

/** Lowercased, accents removed, for matching ("Café" finds "cafe"). */
val String.searchKey: String
    get() = Normalizer.normalize(this, Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").lowercase().trim()
