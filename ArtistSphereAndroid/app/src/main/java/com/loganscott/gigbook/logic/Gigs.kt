package com.loganscott.gigbook.logic

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.TemporalAdjusters
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.Serializable

// The gig tracker: gigs, money and miles, kept on the phone. A port of GigBook/Gig.swift,
// Logic/GigMath.swift and Logic/GigPlan.swift.

/** Whether a gig is happening. Only confirmed gigs count toward money totals and the tax export. */
enum class GigStatus(val label: String) {
    HOLD("Hold"), CONFIRMED("Confirmed"), CANCELLED("Cancelled");

    val counts get() = this == CONFIRMED
}

/** One gig. Stored on the phone as JSON (GigStore). Times are epoch milliseconds. */
@Serializable
data class Gig(
    val uid: String = UUID.randomUUID().toString(),
    val date: Long = System.currentTimeMillis(),
    val venueName: String = "",
    val venueAddress: String = "",
    val latitude: Double? = null,
    val longitude: Double? = null,
    val pay: Double = 0.0,
    val expenses: Double = 0.0,
    /** Miles driven (already doubled when it's a round trip). */
    val miles: Double = 0.0,
    val paid: Boolean = false,
    val setlist: String = "",
    val notes: String = "",
    val createdAt: Long = System.currentTimeMillis(),
    /** A GigStatus name (stored as text so new statuses never break old data). */
    val statusRaw: String = GigStatus.CONFIRMED.name,
    val loadIn: Long? = null,
    /** Set length in minutes; 0 when not set. `date` is when the set starts. */
    val setMinutes: Int = 0,
    val contactName: String = "",
    val contactPhone: String = "",
    val contactEmail: String = "",
    val paymentMethod: String = "",
    /** The marketplace booking this gig came from, or "" for gigs added by hand. */
    val bookingId: String = "",
) {
    val status get() = runCatching { GigStatus.valueOf(statusRaw) }.getOrDefault(GigStatus.CONFIRMED)
    val start: Instant get() = Instant.ofEpochMilli(date)
    val loadInAt: Instant? get() = loadIn?.let { Instant.ofEpochMilli(it) }
    val title get() = venueName.ifEmpty { "Untitled gig" }
    val hasPlace get() = latitude != null && longitude != null

    val figures get() = GigFigures(start, venueName, venueAddress, pay, expenses, miles, paid, notes, status)
    val details get() = GigDetails(venueName, venueAddress, start, loadInAt, setMinutes, contactName, contactPhone, contactEmail, setlist, notes)

    companion object {
        /** A gig filled in from an accepted booking. */
        fun importing(i: GigImport) = Gig(
            date = i.date.toEpochMilli(), bookingId = i.bookingId, venueName = i.venue, venueAddress = i.address,
            latitude = i.latitude, longitude = i.longitude, pay = i.pay, loadIn = i.loadIn?.toEpochMilli(),
            setMinutes = i.setMinutes, contactName = i.contactName, contactPhone = i.contactPhone,
            contactEmail = i.contactEmail, notes = i.notes,
        )

        /** Next Friday (or today if it's Friday) at 8 pm: a decent guess for a new gig. */
        fun nextShowTime(zone: ZoneId = ZoneId.systemDefault()): Instant =
            LocalDate.now(zone).with(TemporalAdjusters.nextOrSame(DayOfWeek.FRIDAY)).atTime(LocalTime.of(20, 0)).atZone(zone).toInstant()
    }
}

data class GigFigures(
    val date: Instant, val venue: String, val address: String, val pay: Double, val expenses: Double,
    val miles: Double, val paid: Boolean, val notes: String = "", val status: GigStatus = GigStatus.CONFIRMED,
)

data class GigTotals(
    val count: Int = 0, val income: Double = 0.0, val received: Double = 0.0, val owed: Double = 0.0,
    val expenses: Double = 0.0, val miles: Double = 0.0, val mileageDeduction: Double = 0.0,
) {
    /** Income minus expenses minus the mileage deduction. */
    val net get() = income - expenses - mileageDeduction
}

object MileageRate {
    /** IRS business standard mileage rates, USD per mile, from the day each started. Add each new year's here. */
    val irsTable = listOf(
        20230101 to 0.655, 20240101 to 0.67, 20250101 to 0.70, 20260101 to 0.725, 20260701 to 0.76,
    )

    fun irs(date: Instant, zone: ZoneId = ZoneId.systemDefault()): Double {
        val d = date.atZone(zone)
        val key = d.year * 10000 + d.monthValue * 100 + d.dayOfMonth
        return irsTable.lastOrNull { it.first <= key }?.second ?: irsTable[0].second
    }

    /** The user's own rate when set, otherwise the IRS rate for that day. */
    fun rate(date: Instant, override: Double?, zone: ZoneId = ZoneId.systemDefault()) =
        if (override != null && override > 0) override else irs(date, zone)
}

object GigMath {
    fun totals(gigs: List<GigFigures>, rateOverride: Double? = null, zone: ZoneId = ZoneId.systemDefault()): GigTotals {
        var t = GigTotals()
        for (g in gigs) {
            if (!g.status.counts) continue
            t = t.copy(
                count = t.count + 1, income = t.income + g.pay,
                received = t.received + if (g.paid) g.pay else 0.0, owed = t.owed + if (g.paid) 0.0 else g.pay,
                expenses = t.expenses + g.expenses, miles = t.miles + g.miles,
                mileageDeduction = t.mileageDeduction + g.miles * MileageRate.rate(g.date, rateOverride, zone),
            )
        }
        return t
    }

    /** A spreadsheet of the confirmed gigs, oldest first, with a totals row. */
    fun csv(all: List<GigFigures>, rateOverride: Double? = null, zone: ZoneId = ZoneId.systemDefault()): String {
        val gigs = all.filter { it.status.counts }
        val day = DateTimeFormatter.ofPattern("yyyy-MM-dd").withZone(zone)
        fun m(v: Double) = String.format(Locale.US, "%.2f", v)
        val rows = mutableListOf(listOf("Date", "Venue", "Address", "Pay", "Paid", "Expenses", "Miles", "Rate per mile", "Mileage deduction", "Notes"))
        for (g in gigs.sortedBy { it.date }) {
            val rate = MileageRate.rate(g.date, rateOverride, zone)
            rows += listOf(day.format(g.date), g.venue, g.address, m(g.pay), if (g.paid) "Yes" else "No", m(g.expenses),
                String.format(Locale.US, "%.1f", g.miles), String.format(Locale.US, "%.3f", rate), m(g.miles * rate), g.notes)
        }
        val t = totals(gigs, rateOverride, zone)
        rows += listOf("Total", "${t.count} gigs", "", m(t.income), "", m(t.expenses), String.format(Locale.US, "%.1f", t.miles),
            "", m(t.mileageDeduction), "Net ${m(t.net)}")
        return rows.joinToString("\r\n") { r -> r.joinToString(",") { csvField(it) } } + "\r\n"
    }

    fun csvField(s: String): String {
        // Quote fields with commas, quotes or line breaks; and neutralize spreadsheet formulas.
        var v = s
        if (v.isNotEmpty() && v[0] in "=+-@" && v.toDoubleOrNull() == null) v = "'$v"
        if (v.none { it == ',' || it == '"' || it == '\n' || it == '\r' }) return v
        return "\"" + v.replace("\"", "\"\"") + "\""
    }
}

/** The parts of a gig that go on the day sheet. */
data class GigDetails(
    val venue: String, val address: String = "", val start: Instant, val loadIn: Instant? = null,
    val setMinutes: Int = 0, val contactName: String = "", val contactPhone: String = "",
    val contactEmail: String = "", val setlist: String = "", val notes: String = "",
)

/** When to remind: before the gig, and the day after if it still isn't paid. */
data class ReminderPlan(val dayOf: Instant? = null, val payChase: Instant? = null)

object GigPlan {
    /** How far ahead of load-in (or the set, when there's no load-in) the day-of reminder goes off. */
    const val DAY_OF_LEAD_SECONDS = 2 * 3600L

    fun reminders(start: Instant, loadIn: Instant?, status: GigStatus, pay: Double, paid: Boolean, now: Instant,
                  zone: ZoneId = ZoneId.systemDefault()): ReminderPlan {
        if (status != GigStatus.CONFIRMED) return ReminderPlan()
        val first = minOf(loadIn ?: start, start)
        val dayOf = first.minusSeconds(DAY_OF_LEAD_SECONDS).takeIf { it > now }
        val noon = start.atZone(zone).toLocalDate().plusDays(1).atTime(12, 0).atZone(zone).toInstant()
        val payChase = if (pay > 0 && !paid && noon > now) noon else null
        return ReminderPlan(dayOf, payChase)
    }

    /**
     * Show day: from 6 hours before load-in (or the set) until the set should be over, plus an hour
     * to pack up. A set with no length is given 3 hours.
     */
    fun isShowDay(start: Instant, loadIn: Instant?, setMinutes: Int, status: GigStatus, now: Instant): Boolean {
        if (status != GigStatus.CONFIRMED) return false
        val from = minOf(loadIn ?: start, start).minusSeconds(6 * 3600L)
        val until = start.plusSeconds((if (setMinutes > 0) setMinutes else 180) * 60L + 3600L)
        return now >= from && now <= until
    }

    /** "Load-in in 1 h 20 min", "Set in 45 min", "On stage now", "Set's over". */
    fun countdown(start: Instant, loadIn: Instant?, setMinutes: Int, now: Instant): String {
        fun until(d: Instant): String {
            val secs = d.epochSecond - now.epochSecond
            return setLength(maxOf(1, ((secs + 59) / 60).toInt()))
        }
        if (loadIn != null && loadIn > now) return "Load-in in ${until(loadIn)}"
        if (start > now) return "Set in ${until(start)}"
        val end = start.plusSeconds((if (setMinutes > 0) setMinutes else 180) * 60L)
        return if (now < end) "On stage now" else "Set's over"
    }

    /** A Google Maps driving-directions link to the venue, or null with nowhere to go. */
    fun directionsURL(address: String, latitude: Double?, longitude: Double?): String? {
        val dest = if (latitude != null && longitude != null) "$latitude,$longitude" else address.trim().ifEmpty { return null }
        return "https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=" + java.net.URLEncoder.encode(dest, "UTF-8")
    }

    /** "45 min", "2 h", "1 h 30 min". */
    fun setLength(minutes: Int): String {
        val h = minutes / 60
        val m = minutes % 60
        if (h == 0) return "$m min"
        return if (m == 0) "$h h" else "$h h $m min"
    }

    /** Plain text for bandmates: where, when and who to ask for. Pay is left out on purpose. */
    fun daySheet(g: GigDetails, zone: ZoneId = ZoneId.systemDefault(), locale: Locale = Locale.getDefault()): String {
        val day = DateTimeFormatter.ofPattern("EEE, MMM d, yyyy", locale).withZone(zone)
        val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).withZone(zone)
        fun t(i: Instant) = time.format(i)
        val lines = mutableListOf(g.venue.ifEmpty { "Gig" }, day.format(g.start))
        if (g.address.isNotEmpty()) lines += g.address
        g.loadIn?.let { lines += "Load-in ${t(it)}" }
        lines += if (g.setMinutes > 0) {
            "Set ${t(g.start)}-${t(g.start.plusSeconds(g.setMinutes * 60L))} (${setLength(g.setMinutes)})"
        } else {
            "Set ${t(g.start)}"
        }
        val contact = listOf(g.contactName, g.contactPhone, g.contactEmail).map { it.trim() }.filter { it.isNotEmpty() }
        if (contact.isNotEmpty()) lines += "Contact: " + contact.joinToString(" · ")
        for ((title, body) in listOf("Setlist" to g.setlist, "Notes" to g.notes)) {
            val b = body.trim()
            if (b.isNotEmpty()) lines += listOf("", title, b)
        }
        return lines.joinToString("\n").replace(' ', ' ')
    }

    /** A tel: or sms: link from a typed phone number, or null if it isn't one. */
    fun phoneURL(s: String, scheme: String = "tel"): String? {
        val digits = s.filter { it in '0'..'9' }
        if (digits.length < 3) return null
        val plus = if (s.trim().startsWith("+")) "+" else ""
        return "$scheme:$plus$digits"
    }

    /** A mailto: link, or null if it doesn't look like an email address. */
    fun emailURL(s: String): String? {
        val t = s.trim()
        if (!t.contains("@") || t.any { it.isWhitespace() }) return null
        return "mailto:$t"
    }
}
