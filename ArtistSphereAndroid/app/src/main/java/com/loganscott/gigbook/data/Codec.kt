package com.loganscott.gigbook.data

import com.google.firebase.Timestamp
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.loganscott.gigbook.logic.*
import java.time.Instant

// Firestore documents <-> the models in logic/. The field names and types are exactly what the
// iPhone app's Codable models write, and what firebase/firestore.rules checks: change all three
// together. Optional values that are null are left out of the document, as Swift does.

typealias Doc = Map<String, Any?>

fun Instant.ts() = Timestamp(epochSecond, nano)

private fun Doc.s(k: String) = this[k] as? String ?: ""
private fun Doc.i(k: String) = (this[k] as? Number)?.toInt() ?: 0
private fun Doc.d(k: String) = (this[k] as? Number)?.toDouble() ?: 0.0
private fun Doc.dOrNull(k: String) = (this[k] as? Number)?.toDouble()
private fun Doc.b(k: String, default: Boolean = false) = this[k] as? Boolean ?: default
private fun Doc.t(k: String): Instant? = when (val v = this[k]) {
    is Timestamp -> Instant.ofEpochSecond(v.seconds, v.nanoseconds.toLong())
    is java.util.Date -> v.toInstant()
    else -> null
}
/** A date that may still be on its way to the server (a pending serverTimestamp): treat it as now. */
private fun Doc.now(k: String) = t(k) ?: Instant.now()
@Suppress("UNCHECKED_CAST")
private fun Doc.list(k: String) = (this[k] as? List<*>).orEmpty().filterIsInstance<Map<String, Any?>>()
private fun Doc.strings(k: String) = (this[k] as? List<*>).orEmpty().filterIsInstance<String>()
@Suppress("UNCHECKED_CAST")
private fun Doc.map(k: String) = this[k] as? Map<String, Any?>

/** The document's fields, with server timestamps that haven't arrived yet estimated. */
fun DocumentSnapshot.fields(): Doc? =
    getData(DocumentSnapshot.ServerTimestampBehavior.ESTIMATE)?.let { it + ("id" to (it["id"] ?: id)) }

object Codec {
    // MARK: Profiles

    fun service(m: Doc) = Service(m.s("id"), m.s("name"), m.i("minutes"), m.d("price"), m.s("details"))
    fun serviceMap(s: Service) = mapOf("id" to s.id, "name" to s.name, "minutes" to s.minutes, "price" to s.price, "details" to s.details)

    fun item(m: Doc) = PortfolioItem(
        m.s("id"), if (m["kind"] == "video") PortfolioItem.Kind.VIDEO else PortfolioItem.Kind.PHOTO,
        m.s("url"), m.s("thumbURL"), m.s("caption"), m.i("seconds"),
    )
    fun itemMap(w: PortfolioItem) = mapOf(
        "id" to w.id, "kind" to w.kind.raw, "url" to w.url, "thumbURL" to w.thumbURL, "caption" to w.caption, "seconds" to w.seconds,
    )

    fun track(m: Doc) = Track(m.s("id"), if (m["kind"] == "link") Track.Kind.LINK else Track.Kind.FILE, m.s("url"), m.s("title"), m.i("seconds"))
    fun trackMap(t: Track) = mapOf("id" to t.id, "kind" to t.kind.raw, "url" to t.url, "title" to t.title, "seconds" to t.seconds)

    fun artist(m: Doc) = ArtistProfile(
        m.s("id"), m.s("name"), ArtistKind.of(m["kind"]), m.s("bio"), m.s("city"), m.strings("genres"),
        m.list("services").map(::service), m.s("photoURL"), m["portfolio"]?.let { m.list("portfolio").map(::item) },
        m.s("instagram"), m.s("soundcloud"), m.s("spotify"), m.s("youtube"), m.s("website"), m.d("minPrice"),
        m.b("published", true), m.now("updatedAt"),
        m["kinds"]?.let { m.strings("kinds").map(ArtistKind::of).distinct() }?.takeIf { it.isNotEmpty() },
        m["tracks"]?.let { m.list("tracks").map(::track) },
    )

    /** For saving: `updatedAt` is stamped by the server (the rules check it). */
    fun artistMap(a: ArtistProfile): Map<String, Any?> = buildMap {
        put("id", a.id); put("name", a.name); put("kind", a.kind.raw); put("bio", a.bio); put("city", a.city)
        // Every role, main one first (the rules check kinds[0] == kind).
        a.kinds?.let { k -> put("kinds", (listOf(a.kind) + k.filter { it != a.kind }).map { it.raw }) }
        put("genres", a.genres); put("services", a.services.map(::serviceMap)); put("photoURL", a.photoURL)
        a.portfolio?.let { put("portfolio", it.map(::itemMap)) }
        a.tracks?.let { put("tracks", it.map(::trackMap)) }
        put("instagram", a.instagram); put("soundcloud", a.soundcloud); put("spotify", a.spotify)
        put("youtube", a.youtube); put("website", a.website); put("minPrice", a.minPrice); put("published", a.published)
        put("updatedAt", FieldValue.serverTimestamp())
    }

    fun venue(m: Doc) = VenueProfile(
        m.s("id"), m.s("name"), VenueKind.of(m["kind"]), m.s("about"), m.s("address"), m.s("city"),
        m.dOrNull("latitude"), m.dOrNull("longitude"), m.i("capacity"), m.strings("genres"), m.s("stage"),
        m.s("soundSystem"), m.s("backline"), m.s("hours"), m.s("typicalPay"), m.s("photoURL"),
        m["portfolio"]?.let { m.list("portfolio").map(::item) }, m.s("contactName"), m.s("phone"), m.s("email"),
        m.s("website"), m.s("instagram"), m.b("published", true), m.now("updatedAt"), m["unclaimed"] == true,
        (m["googlePlaceId"] as? String)?.takeIf { it.isNotEmpty() },
    )

    fun venueMap(v: VenueProfile): Map<String, Any?> = buildMap {
        put("id", v.id); put("name", v.name); put("kind", v.kind.raw); put("about", v.about); put("address", v.address)
        put("city", v.city); v.latitude?.let { put("latitude", it) }; v.longitude?.let { put("longitude", it) }
        put("capacity", v.capacity); put("genres", v.genres); put("stage", v.stage); put("soundSystem", v.soundSystem)
        put("backline", v.backline); put("hours", v.hours); put("typicalPay", v.typicalPay); put("photoURL", v.photoURL)
        v.portfolio?.let { put("portfolio", it.map(::itemMap)) }
        put("contactName", v.contactName); put("phone", v.phone); put("email", v.email); put("website", v.website)
        put("instagram", v.instagram); put("published", v.published); put("updatedAt", FieldValue.serverTimestamp())
    }

    fun label(m: Doc) = LabelProfile(
        m.s("id"), m.s("name"), LabelKind.of(m["kind"]), m.s("about"), m.s("city"), m.strings("genres"),
        m.strings("roster"), m.b("acceptingDemos", true), m.s("demoNotes"), m.s("photoURL"),
        m["portfolio"]?.let { m.list("portfolio").map(::item) }, m.s("contactName"), m.s("phone"), m.s("email"),
        m.s("website"), m.s("instagram"), m.s("soundcloud"), m.s("spotify"), m.b("published", true), m.now("updatedAt"),
        m["unclaimed"] == true,
    )

    fun labelMap(l: LabelProfile): Map<String, Any?> = buildMap {
        put("id", l.id); put("name", l.name); put("kind", l.kind.raw); put("about", l.about); put("city", l.city)
        put("genres", l.genres); put("roster", l.roster); put("acceptingDemos", l.acceptingDemos); put("demoNotes", l.demoNotes)
        put("photoURL", l.photoURL); l.portfolio?.let { put("portfolio", it.map(::itemMap)) }
        put("contactName", l.contactName); put("phone", l.phone); put("email", l.email); put("website", l.website)
        put("instagram", l.instagram); put("soundcloud", l.soundcloud); put("spotify", l.spotify)
        put("published", l.published); put("updatedAt", FieldValue.serverTimestamp())
    }

    // MARK: Bookings

    fun booking(m: Doc) = Booking(
        m.s("id"), m.s("venueId"), m.s("artistId"), m.s("venueName"), m.s("artistName"), m.s("venueAddress"),
        m.dOrNull("venueLatitude"), m.dOrNull("venueLongitude"), m.s("venueContactName"), m.s("venuePhone"),
        m.s("venueEmail"), m.s("serviceName"), m.now("date"), m.t("loadIn"), m.i("setMinutes"), m.d("offer"),
        BookingStatus.of(m["status"]), m.s("lastBy"), m.now("createdAt"), m.now("updatedAt"),
        if (m["bookerRole"] == "label") Role.LABEL else null, (m["placeName"] as? String)?.takeIf { it.isNotEmpty() },
    )

    /** A new booking: both dates are stamped by the server. */
    fun bookingMap(b: Booking): Map<String, Any?> = buildMap {
        put("id", b.id); put("venueId", b.venueId); put("artistId", b.artistId); put("venueName", b.venueName)
        put("artistName", b.artistName); put("venueAddress", b.venueAddress)
        b.venueLatitude?.let { put("venueLatitude", it) }; b.venueLongitude?.let { put("venueLongitude", it) }
        put("venueContactName", b.venueContactName); put("venuePhone", b.venuePhone); put("venueEmail", b.venueEmail)
        put("serviceName", b.serviceName); put("date", b.date.ts()); b.loadIn?.let { put("loadIn", it.ts()) }
        put("setMinutes", b.setMinutes); put("offer", b.offer); put("status", b.status.raw); put("lastBy", b.lastBy)
        put("createdAt", FieldValue.serverTimestamp()); put("updatedAt", FieldValue.serverTimestamp())
        if (b.bookerRole == Role.LABEL) put("bookerRole", "label")
        b.placeName?.let { put("placeName", it.clipped(120)) }
    }

    fun message(m: Doc) = Message(m.s("id"), m.s("from"), m.s("text"), m.now("at"))

    // MARK: Social

    fun place(m: Doc?) = m?.let { PostPlace(it.s("name"), it.s("address"), it.s("city"), it.d("latitude"), it.d("longitude")) }
    fun placeMap(p: PostPlace) = mapOf("name" to p.name, "address" to p.address, "city" to p.city, "latitude" to p.latitude, "longitude" to p.longitude)

    fun tag(m: Doc) = PostTag(m.s("uid"), Role.of(m["role"]) ?: Role.ARTIST, m.s("name"), m.s("photoURL"))
    fun tagMap(t: PostTag) = mapOf("uid" to t.uid, "role" to t.role.raw, "name" to t.name, "photoURL" to t.photoURL)

    fun post(m: Doc) = Post(
        m.s("id"), m.s("authorId"), Role.of(m["authorRole"]) ?: Role.ARTIST, m.s("authorName"), m.s("authorPhotoURL"),
        m.s("authorCity"), PostKind.of(m["kind"]), m.s("text"), m.s("link"), m.s("photoURL"),
        m["media"]?.let { m.list("media").map(::item) }, place(m.map("place")),
        m["tags"]?.let { m.list("tags").map(::tag) }, m["tagged"]?.let { m.strings("tagged") }, m.strings("genres"),
        m.t("gigDate"), m.d("pay"), m.i("setMinutes"), m.i("likeCount"), m.i("commentCount"), m.now("createdAt"),
    )

    /** A new post (already `prepared()`): `createdAt` is stamped by the server. */
    fun postMap(p: Post): Map<String, Any?> = buildMap {
        put("id", p.id); put("authorId", p.authorId); put("authorRole", p.authorRole.raw); put("authorName", p.authorName)
        put("authorPhotoURL", p.authorPhotoURL); put("authorCity", p.authorCity); put("kind", p.kind.raw)
        put("text", p.text); put("link", p.link); put("photoURL", p.photoURL)
        p.media?.let { put("media", it.map(::itemMap)) }
        p.place?.let { put("place", placeMap(it)) }
        p.tags?.let { put("tags", it.map(::tagMap)) }
        p.tagged?.let { put("tagged", it) }
        put("genres", p.genres); p.gigDate?.let { put("gigDate", it.ts()) }
        put("pay", p.pay); put("setMinutes", p.setMinutes); put("likeCount", 0); put("commentCount", 0)
        put("createdAt", FieldValue.serverTimestamp())
    }

    fun comment(m: Doc) = Comment(m.s("id"), m.s("from"), Role.of(m["fromRole"]) ?: Role.ARTIST, m.s("fromName"),
        m.s("fromPhotoURL"), m.s("text"), m.now("at"))

    fun follow(m: Doc) = Follow(
        m.s("id"), m.s("follower"), Role.of(m["followerRole"]) ?: Role.ARTIST, m.s("followerName"),
        m.s("followerPhotoURL"), m.s("target"), Role.of(m["targetRole"]) ?: Role.ARTIST, m.s("targetName"),
        m.s("targetPhotoURL"), m.now("at"),
    )

    fun review(m: Doc) = Review(m.s("id"), m.s("bookingId"), m.s("reviewer"), Role.of(m["reviewerRole"]) ?: Role.ARTIST,
        m.s("reviewerName"), m.s("subject"), m.i("stars"), m.s("text"), m.now("at"))

    // MARK: Messages and activity

    fun chat(m: Doc) = Chat(
        m.s("id"), m.strings("members"),
        m.map("names").orEmpty().mapValues { it.value as? String ?: "" },
        m.map("photos").orEmpty().mapValues { it.value as? String ?: "" },
        m.map("roles").orEmpty().mapNotNull { (k, v) -> Role.of(v)?.let { k to it } }.toMap(),
        m.s("lastText"), m.s("lastFrom"), m.now("lastAt"),
        m.map("read").orEmpty().let { r -> r.keys.mapNotNull { k -> r.t(k)?.let { k to it } }.toMap() },
    )

    fun activity(m: Doc): Activity? {
        val kind = ActivityKind.of(m["kind"]) ?: return null
        return Activity(m.s("id"), m.s("to"), m.s("from"), Role.of(m["fromRole"]) ?: Role.ARTIST, m.s("fromName"),
            m.s("fromPhotoURL"), kind, m.s("postId"), m.s("ref"), m.s("text"), (m["stars"] as? Number)?.toInt(), m.now("at"))
    }

    // MARK: Payments

    fun payment(m: Doc) = Payment(
        m.s("id"), m.s("from"), m.s("to"), m.s("fromName"), m.s("toName"), Role.of(m["fromRole"]) ?: Role.ARTIST,
        Role.of(m["toRole"]) ?: Role.ARTIST, m.strings("participants"), m.i("amount"), m.i("fee"), m.i("total"),
        m.s("currency").ifEmpty { "usd" }, PayMethod.of(m["method"]), m.s("note"), m.s("bookingId"),
        PaymentStatus.of(m["status"]), m.now("createdAt"), m.now("updatedAt"),
    )

    fun payout(m: Doc) = PayoutAccount(m.s("accountId"), m.b("ready"), m.b("detailsSubmitted"))

    // MARK: Tickets

    private fun counts(m: Doc?) = m.orEmpty().mapValues { (it.value as? Number)?.toInt() ?: 0 }

    fun event(m: Doc) = EventListing(
        m.s("id"), m.s("hostId"), Role.of(m["hostRole"]) ?: Role.ARTIST, m.s("hostName"), m.s("hostPhotoURL"),
        m.s("title"), m.s("details"), m.now("startsAt"), m.s("timeZone").ifEmpty { "America/New_York" },
        place(m.map("place")) ?: PostPlace(),
        m.list("tiers").map { TicketTier(it.s("id"), it.s("name"), it.i("price"), it.i("capacity"), it.s("details")) },
        counts(m.map("sold")), counts(m.map("held")), EventStatus.of(m["status"]),
    )

    fun order(m: Doc) = TicketOrder(
        m.s("id"), m.s("eventId"), m.s("hostId"), m.s("name"), m.s("email"),
        m.list("lines").map { OrderLine(it.s("tierId"), it.s("name"), it.i("price"), it.i("qty")) },
        m.i("count"), m.i("subtotal"), m.i("fee"), m.i("total"), OrderStatus.of(m["status"]),
    )

    fun ticket(m: Doc) = Ticket(m.s("id"), m.s("eventId"), m.s("orderId"), m.s("tierId"), m.s("tierName"),
        m.s("holderName"), m.i("n").coerceAtLeast(1), m.i("of").coerceAtLeast(1), TicketStatus.of(m["status"]))
}
