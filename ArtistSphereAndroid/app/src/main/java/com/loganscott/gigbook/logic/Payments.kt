package com.loganscott.gigbook.logic

import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.util.Currency
import java.util.Locale

// Payments between artists and venues through Stripe Connect. A port of GigBook/Logic/Payments.swift;
// the server side is firebase/functions/payments.js. The fee numbers must match both.
//   payouts/{uid}     PayoutAccount   the user's Stripe account and whether it can be paid
//   payments/{id}     Payment         one payment (the ID is Stripe's PaymentIntent ID)

object PayMath {
    const val CARD_PERMILLE = 29
    const val CARD_FIXED_CENTS = 30
    const val BANK_PERMILLE = 8
    const val BANK_CAP_CENTS = 500
    const val PLATFORM_PERMILLE = 29
    const val PLATFORM_CAP_CENTS = 7500
    const val PLATFORM_FLOOR_PERMILLE = 5
    const val TICKET_PERMILLE = 50
    const val TICKET_FIXED_CENTS = 99
    const val MIN_CENTS = 100
    const val MAX_CENTS = 1_000_000
    const val BANK_MAX_CENTS = 5_000_000

    /** amount: what the recipient gets; platform: Artist Sphere's cut; fee: what the payer adds; total: charged. */
    data class Quote(val amount: Int, val platform: Int, val fee: Int, val total: Int)

    fun platformCut(amount: Int): Int {
        val cap = maxOf(PLATFORM_CAP_CENTS, (amount * PLATFORM_FLOOR_PERMILLE + 500) / 1000)
        return minOf(cap, (amount * PLATFORM_PERMILLE + 500) / 1000)
    }

    fun quote(amount: Int) = charge(amount, platformCut(amount))

    fun bankQuote(amount: Int): Quote {
        val platform = platformCut(amount)
        val net = amount + platform
        var total = (net * 1000 + (1000 - BANK_PERMILLE) - 1) / (1000 - BANK_PERMILLE)
        if (total - net > BANK_CAP_CENTS) total = net + BANK_CAP_CENTS
        return Quote(amount, platform, total - amount, total)
    }

    fun quote(amount: Int, method: PayMethod) = if (method == PayMethod.BANK) bankQuote(amount) else quote(amount)

    fun max(method: PayMethod) = if (method == PayMethod.BANK) BANK_MAX_CENTS else MAX_CENTS

    fun ticketQuote(subtotal: Int, count: Int) =
        charge(subtotal, (subtotal * TICKET_PERMILLE + 500) / 1000 + TICKET_FIXED_CENTS * count)

    /** The smallest charge that still leaves `amount` (plus the platform cut) after Stripe's card fee. */
    fun charge(amount: Int, platform: Int): Quote {
        val net = amount + platform + CARD_FIXED_CENTS
        val total = (net * 1000 + (1000 - CARD_PERMILLE) - 1) / (1000 - CARD_PERMILLE)
        return Quote(amount, platform, total - amount, total)
    }

    fun cents(dollars: Double): Int = if (!dollars.isFinite()) 0 else Math.round(dollars * 100).toInt()

    fun dollars(cents: Int) = cents / 100.0

    /** Why this amount can't be sent this way, or null if it's fine. */
    fun problem(cents: Int, method: PayMethod = PayMethod.CARD): String? {
        if (cents < MIN_CENTS) return "The smallest payment is ${format(MIN_CENTS)}."
        if (method == PayMethod.CARD && cents > MAX_CENTS && cents <= BANK_MAX_CENTS) {
            return "Card payments go up to ${format(MAX_CENTS)}. Pay from a bank account for up to ${format(BANK_MAX_CENTS)}."
        }
        val most = max(method)
        if (cents > most) return "The largest payment is ${format(most)}. Split it into more than one."
        return null
    }

    /** The venue fee as one published rule, built from the constants above so it can't drift from them. */
    val feeRule: String get() {
        fun pct(permille: Int) = if (permille % 10 == 0) "${permille / 10}%" else "${permille / 10}.${permille % 10}%"
        return "Artists keep 100%. The venue pays a service fee on top: Artist Sphere's ${pct(PLATFORM_PERMILLE)} " +
            "(at most ${format(PLATFORM_CAP_CENTS)} a gig) plus payment processing, which is ${pct(BANK_PERMILLE)} " +
            "(at most ${format(BANK_CAP_CENTS)}) from a bank account or ${pct(CARD_PERMILLE)} + ${CARD_FIXED_CENTS}¢ by card."
    }

    /** Payments are in US dollars whatever the phone's region. */
    fun format(cents: Int): String = NumberFormat.getCurrencyInstance(Locale.US).format(dollars(cents))
}

/** Money in the phone's own currency (the gig tracker and asking prices). */
fun money(v: Double): String = NumberFormat.getCurrencyInstance().apply {
    runCatching { currency = Currency.getInstance(Locale.getDefault()) }
}.format(v)

fun priceText(p: Double) = if (p > 0) money(p) else "Ask"

enum class PayMethod(val raw: String, val label: String) {
    /** ACH Direct Debit: 0.8% (at most $5); clears in up to 4 business days. */
    BANK("bank", "Bank account"),
    /** Card or Google Pay: 2.9% + 30¢; instant. */
    CARD("card", "Card or Google Pay");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s }
    }
}

enum class PaymentStatus(val raw: String, val label: String) {
    PENDING("pending", "Not finished"), PROCESSING("processing", "On its way"), SUCCEEDED("succeeded", "Paid"),
    FAILED("failed", "Failed"), CANCELED("canceled", "Canceled"), REFUNDED("refunded", "Refunded"),
    DISPUTED("disputed", "Disputed");

    companion object {
        fun of(s: Any?) = entries.firstOrNull { it.raw == s } ?: PENDING
    }
}

data class Payment(
    val id: String = "", val from: String, val to: String, val fromName: String = "", val toName: String = "",
    val fromRole: Role, val toRole: Role, val participants: List<String> = emptyList(),
    /** Cents: what the recipient gets, the service fee, what the payer was charged. */
    val amount: Int, val fee: Int = 0, val total: Int = 0, val currency: String = "usd",
    val method: PayMethod? = null, val note: String = "", val bookingId: String = "",
    val status: PaymentStatus = PaymentStatus.PENDING,
    val createdAt: Instant = Instant.now(), val updatedAt: Instant = Instant.now(),
) {
    companion object {
        const val NOTE_LENGTH = 200
    }

    fun sentBy(me: String) = from == me
    fun otherName(me: String) = if (me == from) toName else fromName
    fun other(me: String) = if (me == from) to else from
}

object PaymentList {
    /** An unfinished payment shows to the payer for an hour, then goes. */
    const val PENDING_SHOWN_SECONDS = 3600L

    fun visible(list: List<Payment>, me: String, blocked: Set<String>, now: Instant = Instant.now()) =
        list.filter { p ->
            if (p.from != me && p.to != me || p.other(me) in blocked) return@filter false
            when (p.status) {
                PaymentStatus.CANCELED -> false
                PaymentStatus.PENDING -> p.from == me && now.epochSecond - p.createdAt.epochSecond < PENDING_SHOWN_SECONDS
                PaymentStatus.FAILED -> p.from == me || p.method == PayMethod.BANK
                else -> true
            }
        }.sortedByDescending { it.createdAt }

    fun paidCents(list: List<Payment>, booking: String, to: String): Int =
        if (booking.isEmpty()) 0
        else list.filter { it.bookingId == booking && it.to == to && it.status == PaymentStatus.SUCCEEDED }.sumOf { it.amount }

    fun totals(list: List<Payment>, me: String, year: Int, zone: ZoneId = ZoneId.systemDefault()): Pair<Int, Int> {
        var r = 0
        var s = 0
        for (p in list) {
            if (p.status != PaymentStatus.SUCCEEDED || p.createdAt.atZone(zone).year != year) continue
            if (p.to == me) r += p.amount
            if (p.from == me) s += p.amount
        }
        return r to s
    }
}

/** Someone you can pay: the other side of your bookings and chats. */
data class PayPerson(val uid: String, val name: String, val role: Role, val photoURL: String = "")

/**
 * Who pays whom. Venues pay the artists they book; artists are the ones getting paid, and fans only
 * buy tickets. firebase/functions/payments.js (paymentsCreate) checks the same.
 */
object PayRules {
    fun canPay(role: Role?) = role?.books == true
    fun canBePaid(role: Role?) = role == Role.ARTIST
    /** Sets up payouts (a Stripe account) to receive booking payments or ticket money. */
    fun getsPaid(role: Role?) = role == Role.ARTIST || role == Role.VENUE
}

object PayPeople {
    /**
     * Artists a venue has booked or messaged: most recent first, one entry each, nobody blocked,
     * never me. Empty for anyone who isn't a venue (PayRules).
     */
    fun from(bookings: List<Booking>, chats: List<Chat>, me: String, myRole: Role, blocked: Set<String>): List<PayPerson> {
        if (!PayRules.canPay(myRole)) return emptyList()
        val out = mutableListOf<Pair<PayPerson, Instant>>()
        fun add(p: PayPerson, at: Instant) {
            if (p.uid.isEmpty() || p.uid == me || p.uid in blocked || p.name.trimmed.isEmpty() || !PayRules.canBePaid(p.role)) return
            val i = out.indexOfFirst { it.first.uid == p.uid }
            if (i >= 0) {
                var (person, time) = out[i]
                if (time < at) time = at
                if (person.photoURL.isEmpty()) person = person.copy(photoURL = p.photoURL)
                out[i] = person to time
            } else {
                out += p to at
            }
        }
        // Bookings are always between an artist and a venue, so a venue's other side is the artist.
        for (b in bookings) if (b.venueId == me) add(PayPerson(b.artistId, b.artistName, Role.ARTIST), b.updatedAt)
        for (c in chats) if (me in c.members && !c.isEmpty) {
            add(PayPerson(c.other(me), c.otherName(me), c.otherRole(me), c.otherPhoto(me)), c.lastAt)
        }
        return out.sortedByDescending { it.second }.map { it.first }
    }
}

/** Where the user's own Stripe account stands. */
data class PayoutAccount(val accountId: String = "", val ready: Boolean = false, val detailsSubmitted: Boolean = false) {
    enum class Stage { NONE, UNFINISHED, READY }

    val stage get() = if (ready) Stage.READY else if (accountId.isEmpty()) Stage.NONE else Stage.UNFINISHED
}
