package com.loganscott.gigbook.logic

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters
import java.util.UUID

// Tickets: artists and venues sell tickets to their own events. A port of GigBook/Logic/Tickets.swift;
// the server is firebase/functions/tickets.js. People with the app buy in it (Stripe's payment
// sheet); people without it buy on artistsphere.app. The host scans QR codes at the door.
//   events/{id}                  EventListing  anyone signed in reads
//   events/{id}/tickets/{code}   Ticket        the host reads (the ID is the QR code's secret)
//   ticketOrders/{id}            TicketOrder   the host reads (their guest list)

/**
 * Event links (artistsphere.app/e/<event>) opened on a phone with the app: an Android App Link
 * (firebase/site/.well-known/assetlinks.json) brings them here instead of the browser, and the app's
 * own ticket screen opens. artistsphere://e/<event> works too. The same as the iPhone app.
 */
object TicketLink {
    val hosts = setOf("artistsphere.app", "www.artistsphere.app", "artistsphere.web.app")

    /** The event ID in a link, or null if it isn't an event link. */
    fun eventId(url: String?): String? {
        val u = runCatching { java.net.URI(url ?: return null) }.getOrNull() ?: return null
        val path = (u.path ?: "").split("/").filter { it.isNotEmpty() }
        val parts = when {
            u.scheme == "artistsphere" -> listOfNotNull(u.host) + path
            u.scheme == "https" && (u.host ?: "").lowercase() in hosts -> path
            else -> return null
        }
        if (parts.size != 2 || parts[0] != "e") return null
        val id = parts[1]
        val ok = id.isNotEmpty() && id.length <= 64 && id.all { it.code < 128 && (it.isLetterOrDigit() || it == '_' || it == '-') }
        return if (ok) id else null
    }
}

/** Limits. firebase/functions/tickets.js checks the same ones. */
object TicketRules {
    /**
     * Who buys tickets in the app (and has Your tickets). Fans, and venues buying to other shows.
     * Artists sell tickets to their own shows rather than buy them.
     */
    fun canBuy(role: Role?) = role == Role.VENUE || role == Role.LABEL || role == Role.FAN

    /** Who sells tickets (makes events): the artists and venues putting on the show. */
    fun canSell(role: Role?) = role == Role.ARTIST || role == Role.VENUE

    const val TITLE_LENGTH = 100
    const val DETAILS_LENGTH = 2000
    const val TIER_NAME_LENGTH = 60
    const val TIER_DETAILS_LENGTH = 200
    const val MAX_TIERS = 8
    const val MIN_PRICE = 100
    const val MAX_PRICE = 100_000
    const val MAX_CAPACITY = 100_000
    const val MAX_PER_ORDER = 10
    const val MAX_DAYS_AHEAD = 730L
    const val SITE = "https://artistsphere.app"
}

enum class EventStatus(val raw: String, val label: String) {
    ON_SALE("onSale", "On sale"), PAUSED("paused", "Sales paused"), CANCELLED("cancelled", "Cancelled");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: ON_SALE
    }
}

data class TicketTier(
    val id: String = newId(), val name: String = "", val price: Int = 0, val capacity: Int = 100, val details: String = "",
) {
    companion object {
        fun newId() = UUID.randomUUID().toString().replace("-", "").lowercase()
    }
}

data class EventListing(
    val id: String = "",
    val hostId: String = "",
    val hostRole: Role = Role.ARTIST,
    val hostName: String = "",
    val hostPhotoURL: String = "",
    val title: String = "",
    val details: String = "",
    val startsAt: Instant = nextSaturdayNight(),
    val timeZone: String = ZoneId.systemDefault().id,
    val place: PostPlace = PostPlace(),
    val tiers: List<TicketTier> = listOf(TicketTier(name = "General admission", price = 2000)),
    val sold: Map<String, Int> = emptyMap(),
    val held: Map<String, Int> = emptyMap(),
    val status: EventStatus = EventStatus.ON_SALE,
) {
    companion object {
        fun nextSaturdayNight(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): Instant {
            val here = now.atZone(zone)
            var d = here.toLocalDate().with(TemporalAdjusters.nextOrSame(DayOfWeek.SATURDAY)).atTime(LocalTime.of(20, 0)).atZone(zone)
            if (!d.isAfter(here)) d = d.plusWeeks(1)
            return d.toInstant()
        }

        /** What one ticket costs with every fee (prices are shown all-in, the FTC's rule). */
        fun allIn(price: Int) = PayMath.ticketQuote(price, 1).total
    }

    fun sold(t: TicketTier) = sold[t.id] ?: 0
    fun held(t: TicketTier) = held[t.id] ?: 0
    fun left(t: TicketTier) = maxOf(0, t.capacity - sold(t) - held(t))
    fun minimumCapacity(t: TicketTier) = sold(t) + held(t)

    val ticketsSold get() = tiers.sumOf { sold(it) }
    val capacity get() = tiers.sumOf { it.capacity }
    val ticketsLeft get() = tiers.sumOf { left(it) }

    fun isPast(now: Instant = Instant.now()) = startsAt < now
    val isCancelled get() = status == EventStatus.CANCELLED
    fun canBuy(now: Instant = Instant.now()) = status == EventStatus.ON_SALE && !isPast(now) && ticketsLeft > 0

    /** The page people without the app buy on. */
    val webURL get() = if (id.isEmpty()) null else "${TicketRules.SITE}/e/$id"

    /** "From $22.96 incl. fees", or "$22.96 incl. fees" when every ticket costs the same. */
    val priceLabel: String
        get() {
            val prices = tiers.map { it.price }.toSet()
            val low = prices.minOrNull() ?: return ""
            val shown = "${PayMath.format(allIn(low))} incl. fees"
            return if (prices.size == 1) shown else "From $shown"
        }

    /** What's wrong before saving, in the words the server would use. */
    fun problems(now: Instant = Instant.now()): List<String> = buildList {
        if (title.trimmed.isEmpty()) add("Give the event a name.")
        if (id.isEmpty() && startsAt <= now) add("The event has to be in the future.")
        if (startsAt > now.plusSeconds(TicketRules.MAX_DAYS_AHEAD * 86400)) add("Events can be up to two years ahead.")
        if (!place.isValid) add("Pick where it is on the map.")
        if (tiers.isEmpty()) add("Add at least one kind of ticket.")
        if (tiers.size > TicketRules.MAX_TIERS) add("Up to ${TicketRules.MAX_TIERS} kinds of ticket.")
        for (t in tiers) {
            val name = t.name.trimmed.ifEmpty { "A ticket" }
            if (t.name.trimmed.isEmpty()) add("Every kind of ticket needs a name, like General admission.")
            if (t.price < TicketRules.MIN_PRICE || t.price > TicketRules.MAX_PRICE) {
                add("$name: tickets are ${PayMath.format(TicketRules.MIN_PRICE)} to ${PayMath.format(TicketRules.MAX_PRICE)}.")
            }
            if (t.capacity < 1 || t.capacity > TicketRules.MAX_CAPACITY) {
                add("$name: how many are for sale? (1 to ${"%,d".format(TicketRules.MAX_CAPACITY)})")
            } else if (t.capacity < minimumCapacity(t)) {
                add("$name: ${minimumCapacity(t)} have already gone, so there must be at least that many.")
            }
        }
    }

    fun canRemove(t: TicketTier) = minimumCapacity(t) == 0

    /** What eventsSave expects. */
    val payload: Map<String, Any>
        get() = buildMap {
            put("title", title.clipped(TicketRules.TITLE_LENGTH))
            put("details", details.clipped(TicketRules.DETAILS_LENGTH))
            put("startsAt", startsAt.toEpochMilli())
            put("timeZone", timeZone)
            put("place", mapOf("name" to place.name.clipped(120), "address" to place.address.clipped(300),
                "city" to place.city.clipped(80), "latitude" to place.latitude, "longitude" to place.longitude))
            put("tiers", tiers.map {
                mapOf("id" to it.id, "name" to it.name.clipped(TicketRules.TIER_NAME_LENGTH), "price" to it.price,
                    "capacity" to it.capacity, "details" to it.details.clipped(TicketRules.TIER_DETAILS_LENGTH))
            })
            put("status", status.raw)
            if (id.isNotEmpty()) put("id", id)
        }
}

enum class OrderStatus(val raw: String, val label: String) {
    PENDING("pending", "Checking out"), PAID("paid", "Paid"), EXPIRED("expired", "Not finished"),
    FAILED("failed", "Not finished"), REFUNDED("refunded", "Refunded"), DISPUTED("disputed", "Disputed");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: PENDING
    }
}

data class OrderLine(val tierId: String, val name: String, val price: Int, val qty: Int)

/** One purchase. The host sees these as the guest list. */
data class TicketOrder(
    val id: String = "", val eventId: String = "", val hostId: String = "", val name: String = "",
    val email: String = "", val lines: List<OrderLine> = emptyList(), val count: Int = 0,
    val subtotal: Int = 0, val fee: Int = 0, val total: Int = 0, val status: OrderStatus = OrderStatus.PENDING,
) {
    /** "2 × General admission, 1 × VIP" */
    val summary get() = lines.joinToString(", ") { "${it.qty} × ${it.name}" }
}

enum class TicketStatus(val raw: String) {
    VALID("valid"), USED("used"), VOID("void");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: VALID
    }
}

data class Ticket(
    val id: String = "", val eventId: String = "", val orderId: String = "", val tierId: String = "",
    val tierName: String = "", val holderName: String = "", val n: Int = 1, val of: Int = 1,
    val status: TicketStatus = TicketStatus.VALID,
)

/** What a ticket's QR code says: "ASTIX1:<event id>:<secret>". functions/tickets.js writes it. */
object TicketCode {
    const val PREFIX = "ASTIX1"

    fun parse(text: String): Pair<String, String>? {
        val parts = text.trim().split(":")
        if (parts.size != 3 || parts[0] != PREFIX) return null
        val event = parts[1]
        val code = parts[2]
        if (event.length !in 1..40 || !event.all { it.isLetterOrDigit() && it.code < 128 || it == '_' }) return null
        if (code.length != 32 || !code.all { it in '0'..'9' || it in 'a'..'f' }) return null
        return event to code
    }

    fun make(eventId: String, code: String) = "$PREFIX:$eventId:$code"
}

/** What happened when a ticket was scanned at the door. */
sealed class ScanResult {
    data class Admit(val tier: String, val name: String, val n: Int, val of: Int) : ScanResult()
    data class AlreadyUsed(val at: Instant?, val tier: String, val name: String) : ScanResult()
    data class Void(val tier: String, val name: String) : ScanResult()
    data object Undone : ScanResult()
    data object OtherEvent : ScanResult()
    data object Unknown : ScanResult()

    companion object {
        /** From ticketsCheckIn's reply. */
        fun of(d: Map<String, Any?>): ScanResult {
            val tier = d["tierName"] as? String ?: ""
            val name = d["holderName"] as? String ?: ""
            return when (d["result"]) {
                "ok" -> Admit(tier, name, (d["n"] as? Number)?.toInt() ?: 1, (d["of"] as? Number)?.toInt() ?: 1)
                "used" -> {
                    val ms = (d["usedAt"] as? Number)?.toLong() ?: 0
                    AlreadyUsed(if (ms > 0) Instant.ofEpochMilli(ms) else null, tier, name)
                }
                "void" -> Void(tier, name)
                "undone" -> Undone
                else -> Unknown
            }
        }
    }

    val isGood get() = this is Admit

    val title
        get() = when (this) {
            is Admit -> "Admit"
            is AlreadyUsed -> "Already scanned"
            is Void -> "Refunded ticket"
            Undone -> "Scan undone"
            OtherEvent -> "Wrong event"
            Unknown -> "Not a valid ticket"
        }

    fun detail(time: (Instant) -> String): String = when (this) {
        is Admit -> {
            val who = listOfNotNull(tier, name.ifEmpty { null }).joinToString(" · ")
            if (of > 1) "$who ($n of $of)" else who
        }
        is AlreadyUsed -> "$tier${if (name.isEmpty()) "" else " · $name"} was scanned${at?.let { " at ${time(it)}" } ?: ""}."
        is Void -> "$tier${if (name.isEmpty()) "" else " · $name"}: this order was refunded or disputed."
        Undone -> "That ticket can be scanned again."
        OtherEvent -> "This ticket is for a different event."
        Unknown -> "This QR code isn't an Artist Sphere ticket for this event."
    }
}

/** What someone is about to buy in the app: how many of each tier. The server prices it again. */
data class TicketCart(val qty: Map<String, Int> = emptyMap()) {
    fun count(t: TicketTier) = qty[t.id] ?: 0
    val count get() = qty.values.sum()

    fun subtotal(e: EventListing) = e.tiers.sumOf { it.price * count(it) }

    fun quote(e: EventListing) = if (count == 0) null else PayMath.ticketQuote(subtotal(e), count)

    /** The most of `t` that can be picked: what's left, within the per-order limit. */
    fun maximum(t: TicketTier, e: EventListing) = maxOf(0, minOf(e.left(t), TicketRules.MAX_PER_ORDER - (count - count(t))))

    fun set(t: TicketTier, n: Int, e: EventListing): TicketCart {
        val v = n.coerceIn(0, maximum(t, e))
        return TicketCart(if (v == 0) qty - t.id else qty + (t.id to v))
    }

    /** Drops tiers that are gone, and trims picks to what's left (the event changes live). */
    fun fit(e: EventListing) = TicketCart(qty.mapNotNull { (id, n) ->
        val tier = e.tiers.firstOrNull { it.id == id } ?: return@mapNotNull null
        val v = minOf(n, e.left(tier))
        if (v == 0) null else id to v
    }.toMap())

    /** What ticketsBuy expects. */
    val items get() = qty.keys.sorted().map { mapOf("tierId" to it, "qty" to (qty[it] ?: 0)) }
}

/** One ticket the signed-in user bought in the app, from ticketsMine / ticketsConfirm. */
data class BoughtTicket(
    val id: String, val tierName: String, val holderName: String, val n: Int, val of: Int,
    val status: TicketStatus, val qr: String,
) {
    /** The first 8 characters, for reading out at the door if the code won't scan. */
    val short get() = id.take(8).uppercase()

    companion object {
        fun of(d: Map<*, *>): BoughtTicket? {
            val id = d["id"] as? String ?: return null
            val qr = d["qr"] as? String ?: return null
            return BoughtTicket(id, d["tierName"] as? String ?: "", d["holderName"] as? String ?: "",
                (d["n"] as? Number)?.toInt() ?: 1, (d["of"] as? Number)?.toInt() ?: 1, TicketStatus.of(d["status"]), qr)
        }
    }
}

/** One of the signed-in user's ticket orders, with the event as it is now. */
data class BoughtOrder(
    val id: String, val status: OrderStatus, val name: String, val lines: List<OrderLine>, val count: Int,
    val subtotal: Int, val fee: Int, val total: Int, val event: Event?, val tickets: List<BoughtTicket>,
) {
    data class Event(
        val id: String, val hostId: String, val title: String, val details: String, val startsAt: Instant,
        val placeName: String, val placeAddress: String, val hostName: String,
        /** onSale, paused, cancelled or past. */
        val status: String,
    )

    val summary get() = lines.joinToString(", ") { "${it.qty} × ${it.name}" }

    /** Still to go to (not over, not cancelled, not refunded). */
    fun isUpcoming(now: Instant = Instant.now()): Boolean {
        val e = event ?: return false
        return status == OrderStatus.PAID && e.status != "cancelled" && e.startsAt.plusSeconds(6 * 3600) > now
    }

    /** Why these tickets won't get anyone in, if they won't. */
    val note: String?
        get() = when {
            status == OrderStatus.REFUNDED -> "Refunded"
            status == OrderStatus.DISPUTED -> "Disputed"
            event?.status == "cancelled" -> "Event cancelled"
            else -> null
        }

    companion object {
        fun of(d: Map<*, *>): BoughtOrder? {
            val id = d["id"] as? String ?: return null
            val lines = (d["lines"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().map {
                OrderLine(it["tierId"] as? String ?: "", it["name"] as? String ?: "",
                    (it["price"] as? Number)?.toInt() ?: 0, (it["qty"] as? Number)?.toInt() ?: 0)
            }
            val e = d["event"] as? Map<*, *>
            val event = (e?.get("id") as? String)?.let { eid ->
                val place = e["place"] as? Map<*, *> ?: emptyMap<String, Any>()
                Event(eid, e["hostId"] as? String ?: "", e["title"] as? String ?: "", e["details"] as? String ?: "",
                    (e["startsAt"] as? String)?.let { runCatching { Instant.parse(it) }.getOrNull() } ?: Instant.EPOCH,
                    place["name"] as? String ?: "", place["address"] as? String ?: "", e["hostName"] as? String ?: "",
                    e["status"] as? String ?: "")
            }
            return BoughtOrder(id, OrderStatus.of(d["status"]), d["name"] as? String ?: "", lines,
                (d["count"] as? Number)?.toInt() ?: lines.sumOf { it.qty }, (d["subtotal"] as? Number)?.toInt() ?: 0,
                (d["fee"] as? Number)?.toInt() ?: 0, (d["total"] as? Number)?.toInt() ?: 0, event,
                (d["tickets"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull { BoughtTicket.of(it) })
        }

        /** Coming up first (soonest first), then the rest (latest first). */
        fun sorted(orders: List<BoughtOrder>, now: Instant = Instant.now()): Pair<List<BoughtOrder>, List<BoughtOrder>> {
            val date = { o: BoughtOrder -> o.event?.startsAt ?: Instant.EPOCH }
            return orders.filter { it.isUpcoming(now) }.sortedBy(date) to orders.filter { !it.isUpcoming(now) }.sortedByDescending(date)
        }
    }
}

object TicketMath {
    /** Paid tickets and what the host gets for them. */
    fun sales(orders: List<TicketOrder>): Pair<Int, Int> {
        val paid = orders.filter { it.status == OrderStatus.PAID }
        return paid.sumOf { it.count } to paid.sumOf { it.subtotal }
    }

    fun checkedIn(tickets: List<Ticket>) = tickets.count { it.status == TicketStatus.USED }

    fun guests(orders: List<TicketOrder>) =
        orders.filter { it.status == OrderStatus.PAID }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

    fun scanned(order: TicketOrder, tickets: List<Ticket>) = tickets.count { it.orderId == order.id && it.status == TicketStatus.USED }

    fun upcoming(events: List<EventListing>, now: Instant = Instant.now()) =
        events.filter { !it.isCancelled && !it.isPast(now) }.sortedBy { it.startsAt }
}
