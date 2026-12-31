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
 * Each account is one of these, chosen at sign-up and never changed. Artists, venues and record labels
 * have public profiles and do business together (venues and labels book artists); fans browse them
 * and buy tickets (no public profile, so they don't post, comment or follow).
 */
enum class Role(val raw: String) {
    ARTIST("artist"), VENUE("venue"), LABEL("label"), FAN("fan");

    val label get() = when (this) { ARTIST -> "Artist"; VENUE -> "Venue"; LABEL -> "Label"; FAN -> "Fan" }

    /** Has a public profile (artists/, venues/ or labels/{uid}) and can post, comment, follow and message. */
    val hasProfile get() = this != FAN

    /** Venues and labels book artists (and pay them); artists are the ones booked. */
    val books get() = this == VENUE || this == LABEL

    /** Where the public profile lives, for artists, venues and labels. */
    val profileCollection get() = when (this) { ARTIST -> "artists"; VENUE -> "venues"; LABEL -> "labels"; FAN -> null }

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

/** What kind of record label. Keep in step with the iPhone Market.swift, the web market.ts and firestore.rules. */
enum class LabelKind(val raw: String, val label: String) {
    INDEPENDENT("independent", "Independent label"), IMPRINT("imprint", "Imprint"), MAJOR("major", "Major label"),
    COLLECTIVE("collective", "Collective / crew"), OTHER("other", "Other");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: OTHER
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

/**
 * A track on an artist's profile ("Your music"): an MP3 or WAV they uploaded, or a link to it somewhere
 * else (SoundCloud, Spotify, YouTube, Bandcamp...). Uploaded files are at portfolio/{uid}/{id}.mp3 or .wav
 * (Music.path), so deleting the account's portfolio folder removes them too. Track in Market.swift.
 */
data class Track(
    val id: String = Portfolio.newId(),
    val kind: Kind = Kind.FILE,
    /** The uploaded file's download URL, or the link. */
    val url: String = "",
    val title: String = "",
    /** Length of an uploaded file; 0 for links. */
    val seconds: Int = 0,
) {
    enum class Kind(val raw: String) { FILE("file"), LINK("link") }

    /** "MP3" or "WAV" for files, or the site a link goes to ("SoundCloud"). */
    val sourceLabel get() = if (kind == Kind.FILE) Music.fileExtension(url)?.uppercase() ?: "Audio" else Music.site(url)

    /** "MP3 · 3:42" or "SoundCloud". */
    val detail get() = if (kind == Kind.FILE && seconds > 0) "$sourceLabel · ${Portfolio.durationLabel(seconds)}" else sourceLabel

    /** The title, or a stand-in when it's empty. */
    val shownTitle get() = title.ifEmpty { if (kind == Kind.LINK) "Listen on $sourceLabel" else "Untitled track" }
}

object Music {
    const val MAX_TRACKS = 10
    const val TITLE_LENGTH = 100
    /** A WAV at CD quality is about 10 MB a minute, so this fits a 9-10 minute WAV. storage.rules matches. */
    const val MAX_FILE_BYTES = 100L * 1024 * 1024
    const val MAX_SECONDS = 2 * 60 * 60
    val fileTypes = listOf("mp3", "wav")

    fun path(uid: String, track: Track, ext: String) = "${Portfolio.FOLDER}/$uid/${track.id}.$ext"

    /** "mp3" or "wav" from a file name or download URL (which has the path encoded before the "?"). */
    fun fileExtension(url: String): String? {
        val name = url.substringBefore("?")
        if (!name.contains('.')) return null
        return name.substringAfterLast('.').lowercase().takeIf { it in fileTypes }
    }

    /** A pasted link, cleaned up: "soundcloud.com/x" becomes "https://soundcloud.com/x". Null if it isn't a web link. */
    fun normalizedLink(text: String): String? {
        var s = text.trim()
        if (s.isEmpty() || s.contains(" ")) return null
        if (s.lowercase().startsWith("http://")) s = "https://" + s.drop(7)
        if (!s.lowercase().startsWith("https://")) s = "https://$s"
        if (s.length > 300) return null
        val host = runCatching { URI(s).host }.getOrNull() ?: return null
        return s.takeIf { host.contains(".") }
    }

    private val known = listOf(
        "soundcloud" to "SoundCloud", "spotify" to "Spotify", "youtube" to "YouTube", "youtu.be" to "YouTube",
        "bandcamp" to "Bandcamp", "music.apple" to "Apple Music", "mixcloud" to "Mixcloud", "tidal" to "Tidal",
        "audiomack" to "Audiomack", "beatport" to "Beatport", "drive.google" to "Google Drive", "dropbox" to "Dropbox",
    )

    /** The site a link goes to, for its label and icon. */
    fun site(link: String): String {
        val host = (runCatching { URI(link).host }.getOrNull() ?: "").lowercase()
        known.firstOrNull { host.contains(it.first) }?.let { return it.second }
        return if (host.startsWith("www.")) host.drop(4) else host.ifEmpty { "Link" }
    }

    /** A title from a file name: "my_track-final.wav" becomes "my track-final". */
    fun titleFromFileName(name: String): String =
        (if (name.contains('.')) name.substringBeforeLast('.') else name).replace('_', ' ').trim().clipped(TITLE_LENGTH)

    /** Clipped to the sizes the database rules allow; null (not saved at all) when empty. */
    fun prepared(tracks: List<Track>): List<Track>? = tracks.filter { it.url.isNotEmpty() }.take(MAX_TRACKS).map {
        it.copy(title = it.title.clipped(TITLE_LENGTH), seconds = if (it.kind == Track.Kind.FILE) it.seconds.coerceIn(0, MAX_SECONDS) else 0)
    }.ifEmpty { null }

    /** Uploaded tracks in `old` that aren't in `kept`: their files can be deleted once the profile is saved. */
    fun removed(old: List<Track>, kept: List<Track>): List<Track> {
        val ids = kept.map { it.id }.toSet()
        val seen = mutableSetOf<String>()
        return old.filter { it.kind == Track.Kind.FILE && it.id !in ids && seen.add(it.id) }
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
    /** Every role they do ("Producer" and "DJ"), main one first. Null for profiles saved with one role. Use `roles`. */
    val kinds: List<ArtistKind>? = null,
    /** Their music: uploaded MP3s and WAVs and links. Null for older profiles. Use `music`. */
    val tracks: List<Track>? = null,
) {
    val work get() = portfolio ?: emptyList()

    /** Tracks, in the order they're shown. */
    val music get() = tracks ?: emptyList()

    /** Every role, main one first. `kind` is always the first (older versions only read `kind`). */
    val roles: List<ArtistKind> get() = kinds?.takeIf { it.isNotEmpty() } ?: listOf(kind)

    /** A copy with these roles; `kind` becomes the first. */
    fun withRoles(list: List<ArtistKind>): ArtistProfile {
        val clean = list.distinct()
        return copy(kinds = clean.ifEmpty { null }, kind = clean.firstOrNull() ?: kind)
    }

    /** "Producer, DJ" */
    val rolesLabel get() = roles.joinToString(", ") { it.label }

    /** Any performing role: performers pick genres and get an artist name. */
    val isPerformer get() = roles.any { it.isPerformer }

    val problems: List<String>
        get() = buildList {
            if (name.trimmed.isEmpty()) add(if (isPerformer) "Add your artist or band name." else "Add your name or business name.")
            if (city.trimmed.isEmpty()) add("Add the city you're based in.")
            if (isPerformer && genres.isEmpty()) add("Pick at least one genre.")
            if (services.isEmpty()) add(
                if (isPerformer) "Add at least one service, like \"DJ set, 2 hours\"."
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
        return withRoles(roles.take(MAX_ROLES)).copy(
            id = uid, name = name.clipped(80), bio = bio.clipped(2000), city = city.clipped(80), genres = genres.take(8),
            services = s, instagram = instagram.clipped(300), soundcloud = soundcloud.clipped(300),
            spotify = spotify.clipped(300), youtube = youtube.clipped(300), website = website.clipped(300),
            photoURL = photoURL.clipped(300), minPrice = s.map { it.price }.filter { it > 0 }.minOrNull() ?: 0.0,
            portfolio = Portfolio.prepared(work), tracks = Music.prepared(music),
        )
    }

    companion object {
        const val MAX_ROLES = 6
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

/** A record label's page: who they are, the sound, the roster and whether they take demos. Labels book
 *  artists for their own shows the same way venues do (Booking.bookerRole). */
data class LabelProfile(
    val id: String = "",
    val name: String = "",
    val kind: LabelKind = LabelKind.INDEPENDENT,
    val about: String = "",
    val city: String = "",
    val genres: List<String> = emptyList(),
    /** Names of artists on the label, in the order they're shown. */
    val roster: List<String> = emptyList(),
    /** Shows a Send a demo button to artists. */
    val acceptingDemos: Boolean = true,
    /** What to send and how ("Private SoundCloud links, 3 tracks max"). */
    val demoNotes: String = "",
    val photoURL: String = "",
    val portfolio: List<PortfolioItem>? = null,
    val contactName: String = "",
    val phone: String = "",
    val email: String = "",
    val website: String = "",
    val instagram: String = "",
    val soundcloud: String = "",
    val spotify: String = "",
    val published: Boolean = true,
    val updatedAt: Instant = Instant.now(),
    /**
     * Set on label pages we made from public listings (tools/seed-labels.mjs) before the label joined.
     * Nobody can sign in to them until the label claims it at artistsphere.app/claim; messages and
     * demos to it are off until then. The app never writes it.
     */
    val unclaimed: Boolean = false,
) {
    val work get() = portfolio ?: emptyList()

    val problems: List<String>
        get() = buildList {
            if (name.trimmed.isEmpty()) add("Add the label's name.")
            if (city.trimmed.isEmpty()) add("Add the city the label is based in.")
            if (phone.trimmed.isEmpty() && email.trimmed.isEmpty()) add("Add a phone number or email so artists can reach you.")
        }

    fun prepared(uid: String): LabelProfile {
        val seen = mutableSetOf<String>()
        return copy(
            id = uid, name = name.clipped(80), city = city.clipped(80), contactName = contactName.clipped(80),
            phone = phone.clipped(80), email = email.clipped(300), website = website.clipped(300),
            instagram = instagram.clipped(300), soundcloud = soundcloud.clipped(300), spotify = spotify.clipped(300),
            photoURL = photoURL.clipped(300), about = about.clipped(2000), demoNotes = demoNotes.clipped(DEMO_NOTES_LENGTH),
            genres = genres.take(8),
            roster = roster.map { it.clipped(80) }.filter { it.isNotEmpty() && seen.add(it.searchKey) }.take(MAX_ROSTER),
            portfolio = Portfolio.prepared(work),
        )
    }

    companion object {
        const val MAX_ROSTER = 50
        const val DEMO_NOTES_LENGTH = 1000
    }
}

/** An artist sending a label a demo: it arrives as a direct message, so the label can reply there. */
object Demo {
    const val TITLE_LENGTH = 120
    const val NOTE_LENGTH = 1200

    fun problems(link: String) = if (Links.url(link) == null) listOf("Add a link to the track (SoundCloud, Dropbox, Google Drive...).") else emptyList()

    /** The message the label gets. */
    fun message(title: String, link: String, note: String): String {
        val url = Links.url(link) ?: link.trim()
        val lines = mutableListOf("Demo" + (if (title.isBlank()) "" else ": ${title.clipped(TITLE_LENGTH)}"), url)
        if (note.isNotBlank()) lines += listOf("", note.clipped(NOTE_LENGTH))
        return lines.joinToString("\n").take(Message.MAX_LENGTH)
    }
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

/** A booking between a venue (or a label) and an artist. The booker's details are copied in for the gig
 *  tracker. A label sits on the venue side with `bookerRole` LABEL; the address is wherever the show is
 *  and `placeName` names the room. */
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
    /** LABEL when a label books; null (a venue) on everything else. */
    val bookerRole: Role? = null,
    /** Where a label's show is ("Flash"). */
    val placeName: String? = null,
) {
    /** Who's on the venue side: a venue or a label. */
    val booker get() = if (bookerRole == Role.LABEL) Role.LABEL else Role.VENUE
    val byLabel get() = booker == Role.LABEL
    /** The room's name: the venue, or where the label's show is. */
    val whereName: String get() = placeName?.trim()?.takeIf { it.isNotEmpty() } ?: if (byLabel) "" else venueName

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
            if (kind != null && kind !in a.roles) return@filter false
            if (maxPrice != null && maxPrice > 0 && a.minPrice > maxPrice) return@filter false
            val hay = (listOf(a.name, a.bio, a.city) + a.roles.map { it.label } + a.genres + a.services.map { it.name })
                .joinToString(" ").searchKey
            words.all { hay.contains(it) }
        }
        // Artists in the venue's city first, then the most recently updated.
        return hits.byCityThenNewest(city.searchKey, { it.city }, { it.updatedAt })
    }
}

/** Discover's label search, done on the published labels. */
object LabelSearch {
    fun filter(
        labels: List<LabelProfile>, text: String = "", city: String = "", demosOnly: Boolean = false,
        blocked: Set<String> = emptySet(),
    ): List<LabelProfile> {
        val words = text.searchKey.split(" ").filter { it.isNotEmpty() }
        val hits = labels.filter { l ->
            if (!l.published || l.id in blocked) return@filter false
            if (demosOnly && !l.acceptingDemos) return@filter false
            val hay = (listOf(l.name, l.about, l.city, l.kind.label) + l.genres + l.roster).joinToString(" ").searchKey
            words.all { hay.contains(it) }
        }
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
        b.id, b.date,
        // A label's show: the room's name, and the label in brackets so the artist knows who booked it.
        if (b.byLabel) (if (b.whereName.isEmpty()) b.venueName else "${b.whereName} (${b.venueName})") else b.venueName,
        b.venueAddress, b.venueLatitude, b.venueLongitude, b.offer, b.loadIn,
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

        val headline = if (b.byLabel) "${b.artistName} for ${b.venueName}" + (if (b.whereName.isEmpty()) "" else " at ${b.whereName}")
                       else "${b.artistName} at ${b.venueName}"
        val lines = mutableListOf("GIG AGREEMENT", headline, "")
        lines += "Date: ${day.format(b.date)}"
        val place = listOf(if (b.byLabel) b.whereName else "", b.venueAddress.trim()).filter { it.isNotEmpty() }.joinToString(", ")
        if (place.isNotEmpty()) lines += "Where: $place"
        b.loadIn?.let { lines += "Load-in: ${t(it)}" }
        lines += if (b.setMinutes > 0) {
            "Set: ${t(b.date)}-${t(b.date.plusSeconds(b.setMinutes * 60L))} (${GigPlan.setLength(b.setMinutes)})"
        } else {
            "Set starts: ${t(b.date)}"
        }
        if (b.serviceName.isNotBlank()) lines += "Service: ${b.serviceName.trim()}"
        lines += "Pay: ${money(b.offer)}, paid by ${b.venueName} through Artist Sphere. ${b.artistName} keeps the full amount; ${if (b.byLabel) "the label" else "the venue"} covers the service fee."
        if (room != null && room.lines.isNotEmpty()) {
            lines += listOf("", "The venue provides")
            lines += room.lines.map { "${it.first}: ${it.second}" }
        }
        val contact = listOf(b.venueContactName, b.venuePhone, b.venueEmail).map { it.trim() }.filter { it.isNotEmpty() }
        if (contact.isNotEmpty()) lines += listOf("", (if (b.byLabel) "Label contact: " else "Venue contact: ") + contact.joinToString(" · "))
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
