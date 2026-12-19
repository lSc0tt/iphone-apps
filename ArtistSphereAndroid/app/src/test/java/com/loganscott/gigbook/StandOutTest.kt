package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

/** Track record, gig agreement, show day, published fee. The same cases as CoreTests/StandOutTests.swift. */
class StandOutTest {
    private val utc = ZoneId.of("UTC")

    private fun review(booking: String, by: String, role: Role) =
        Review("${booking}_$by", booking, by, role, by, "A", 5)

    private fun at(h: Int, m: Int = 0): Instant = ZonedDateTime.of(2027, 1, 8, h, m, 0, 0, utc).toInstant()

    @Test fun trackRecordCountsGigsAndRepeatVenues() {
        val reviews = listOf(
            review("b1", "flash", Role.VENUE),
            review("b2", "flash", Role.VENUE),
            review("b3", "echo", Role.VENUE),
            review("b4", "other", Role.ARTIST),
        )
        val r = TrackRecord(reviews, Role.ARTIST)
        assertEquals(3, r.gigs)
        assertEquals(2, r.partners)
        assertEquals(1, r.repeatPartners)
        assertEquals("3 gigs on Artist Sphere · 1 venue rebooked", r.label)
    }

    @Test fun trackRecordOnAVenuePageCountsArtists() {
        assertEquals("1 gig on Artist Sphere", TrackRecord(listOf(review("b1", "lo", Role.ARTIST)), Role.VENUE).label)
        assertEquals("", TrackRecord(emptyList(), Role.ARTIST).label)
    }

    @Test fun showDayWindow() {
        fun on(now: Instant, status: GigStatus = GigStatus.CONFIRMED) = GigPlan.isShowDay(at(21), at(19), 120, status, now)
        assertFalse("more than 6 hours before load-in", on(at(12)))
        assertTrue(on(at(13)))
        assertTrue("packing up after a 2-hour set", on(at(23, 59)))
        assertFalse("the next morning", on(at(0).plusSeconds(86400 + 3600)))
        assertFalse(on(at(20), GigStatus.HOLD))
    }

    @Test fun countdown() {
        assertEquals("Load-in in 1 h 20 min", GigPlan.countdown(at(21), at(19), 60, at(17, 40)))
        assertEquals("Set in 45 min", GigPlan.countdown(at(21), at(19), 60, at(20, 15)))
        assertEquals("On stage now", GigPlan.countdown(at(21), at(19), 60, at(21, 30)))
        assertEquals("Set's over", GigPlan.countdown(at(21), at(19), 60, at(22, 30)))
    }

    @Test fun directions() {
        assertEquals("https://www.google.com/maps/dir/?api=1&travelmode=driving&destination=38.9%2C-77.0",
            GigPlan.directionsURL("", 38.9, -77.0))
        assertNotNull(GigPlan.directionsURL("1 Main St", null, null))
        assertNull(GigPlan.directionsURL("  ", null, null))
    }

    @Test fun agreementHasTheTermsAndWhatTheVenueProvides() {
        val b = Booking(
            venueId = "V", artistId = "A", venueName = "Flash", artistName = "DJ Lo", date = at(21), lastBy = "V",
            loadIn = at(20), setMinutes = 120, offer = 300.0, venuePhone = "202-555-0100", status = BookingStatus.ACCEPTED,
        )
        val room = GigAgreement.Room("Corner riser", "Funktion-One", "", 200)
        val text = GigAgreement.text(b, room, { "$${it.toInt()}" }, utc, Locale.US)
        assertTrue(text.startsWith("GIG AGREEMENT\nDJ Lo at Flash"))
        assertTrue(text, text.contains("Load-in: 8:00 PM"))
        assertTrue(text, text.contains("Set: 9:00 PM-11:00 PM (2 h)"))
        assertTrue(text.contains("Pay: $300, paid by Flash through Artist Sphere. DJ Lo keeps the full amount"))
        assertTrue(text.contains("Sound: Funktion-One"))
        assertTrue(text.contains("Capacity: 200"))
        assertFalse("empty fields are left out", text.contains("Backline"))
        assertTrue(text.contains("Venue contact: 202-555-0100"))
        assertTrue(text.contains("Status: Booked"))
    }

    @Test fun ticketLinks() {
        assertEquals("abc_12-X", TicketLink.eventId("https://artistsphere.app/e/abc_12-X"))
        assertEquals("abc", TicketLink.eventId("https://WWW.artistsphere.app/e/abc?utm=1"))
        assertEquals("abc", TicketLink.eventId("artistsphere://e/abc"))
        assertNull(TicketLink.eventId("https://example.com/e/abc"))
        assertNull(TicketLink.eventId("https://artistsphere.app/e/abc/extra"))
        assertNull(TicketLink.eventId("https://artistsphere.app/e/a%20b"))
        assertNull(TicketLink.eventId("artistsphere://payouts/done"))
        assertNull(TicketLink.eventId(null))
    }

    @Test fun feeRuleMatchesTheNumbers() {
        assertEquals(
            "Artists keep 100%. The venue pays a service fee on top: Artist Sphere's 2.9% (at most $75.00 a gig) " +
                "plus payment processing, which is 0.8% (at most $5.00) from a bank account or 2.9% + 30¢ by card.",
            PayMath.feeRule,
        )
    }
}
