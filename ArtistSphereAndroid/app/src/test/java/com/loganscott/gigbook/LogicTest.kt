package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** The Android port of the shared logic. The same cases as CoreTests on the iPhone side and functions/test. */
class LogicTest {
    private val now = Instant.ofEpochSecond(1_796_644_800) // Dec 2026
    private val utc = ZoneId.of("UTC")

    @Test fun feesMatchTheServer() {
        // README: on a $200 payment the payer pays $212.26 and Artist Sphere keeps $5.80.
        val q = PayMath.quote(20000)
        assertEquals(21226, q.total)
        assertEquals(580, q.platform)
        // A $20 ticket shows as $22.96 incl. fees.
        assertEquals(2296, EventListing.allIn(2000))
        // Bank fees are capped: a $10,000 booking costs $80 by bank.
        assertEquals(8000, PayMath.bankQuote(1_000_000).fee)
        assertNotNull(PayMath.problem(2_000_000, PayMethod.CARD))
        assertNull(PayMath.problem(2_000_000, PayMethod.BANK))
    }

    @Test fun venuesBookOrAgreeInsteadOfAccepting() {
        val pitch = Booking(id = "b", venueId = "v", artistId = "a", venueName = "Flash", artistName = "DJ Lo", date = now.plusSeconds(86400), lastBy = "a")
        assertEquals("Book DJ Lo", BookingRules.label(BookingAction.ACCEPT, pitch, "v", "$300"))
        assertEquals("Agree to $300", BookingRules.label(BookingAction.ACCEPT, pitch.copy(status = BookingStatus.COUNTERED), "v", "$300"))
        assertEquals("Accept", BookingRules.label(BookingAction.ACCEPT, pitch.copy(lastBy = "v"), "a", "$300"))
        assertEquals("Decline", BookingRules.label(BookingAction.DECLINE, pitch, "v", "$300"))
        assertTrue(TicketRules.canBuy(Role.VENUE))
        assertTrue(TicketRules.canBuy(Role.FAN))
        assertFalse(TicketRules.canBuy(Role.ARTIST))
        assertFalse(TicketRules.canSell(Role.FAN))
        assertFalse(Role.FAN.hasProfile)
        assertEquals(null, Role.FAN.profileCollection)
        assertEquals(Role.FAN, Role.of("fan"))
        // Only venues pay, and only artists get paid.
        assertTrue(PayRules.canPay(Role.VENUE))
        assertFalse(PayRules.canPay(Role.ARTIST))
        assertFalse(PayRules.canPay(Role.FAN))
        assertEquals(emptyList<PayPerson>(), PayPeople.from(listOf(pitch), emptyList(), "a", Role.ARTIST, emptySet()))
        assertEquals(listOf("a"), PayPeople.from(listOf(pitch), emptyList(), "v", Role.VENUE, emptySet()).map { it.uid })
    }

    @Test fun bookingRules() {
        val b = Booking(id = "b", venueId = "v", artistId = "a", venueName = "Flash", artistName = "DJ", date = now.plusSeconds(86400), lastBy = "v")
        assertEquals(listOf(BookingAction.ACCEPT, BookingAction.COUNTER, BookingAction.DECLINE), BookingRules.actions(b, "a", now))
        assertEquals(listOf(BookingAction.CANCEL), BookingRules.actions(b, "v", now))
        assertTrue(b.waitingOn("a"))
        assertEquals(emptyList<BookingAction>(), BookingRules.actions(b, "x", now))
    }

    @Test fun postsArePreparedLikeTheRulesExpect() {
        val p = Post(authorId = "me", authorRole = Role.ARTIST, text = "  hi  ", kind = PostKind.UPDATE, pay = 50.0,
            tags = listOf(PostTag("me", Role.ARTIST, "Me"), PostTag("x", Role.VENUE, "Flash"), PostTag("x", Role.VENUE, "Flash"))).prepared()
        assertEquals("hi", p.text)
        assertEquals(0.0, p.pay, 0.0)
        assertEquals(listOf("x"), p.tagged)
        assertTrue(Post(authorRole = Role.VENUE, kind = PostKind.AVAILABLE, text = "x").problems(now = now).isNotEmpty())
    }

    @Test fun ticketCart() {
        val e = EventListing(id = "ev1", startsAt = now.plusSeconds(10 * 86400),
            tiers = listOf(TicketTier("ga", "GA", 2000, 100), TicketTier("vip", "VIP", 5000, 10)), sold = mapOf("vip" to 8), held = mapOf("vip" to 1))
        var cart = TicketCart().set(e.tiers[1], 5, e)
        assertEquals(1, cart.count(e.tiers[1]))
        cart = cart.set(e.tiers[0], 50, e)
        assertEquals(TicketRules.MAX_PER_ORDER, cart.count)
        assertEquals(PayMath.ticketQuote(cart.subtotal(e), cart.count), cart.quote(e))
        assertEquals(mapOf("ga" to 3), TicketCart(mapOf("ga" to 3, "vip" to 2, "gone" to 1)).fit(e.copy(sold = mapOf("vip" to 10))).qty)
        assertNotNull(TicketCode.parse("ASTIX1:ev1:" + "a".repeat(32)))
        assertNull(TicketCode.parse("ASTIX1:ev1:" + "A".repeat(32)))
    }

    @Test fun gigMath() {
        val d = Instant.parse("2026-08-01T20:00:00Z")
        val gigs = listOf(
            GigFigures(d, "Flash", "", 300.0, 20.0, 100.0, paid = true),
            GigFigures(d, "Hold", "", 500.0, 0.0, 0.0, paid = false, status = GigStatus.HOLD),
        )
        val t = GigMath.totals(gigs, zone = utc)
        assertEquals(1, t.count)
        assertEquals(76.0, t.mileageDeduction, 0.001)
        assertEquals("'=SUM(A1)", GigMath.csvField("=SUM(A1)"))
        assertEquals("\"a,b\"", GigMath.csvField("a,b"))
        assertEquals("1 h 30 min", GigPlan.setLength(90))
        assertEquals("tel:+15551234", GigPlan.phoneURL("+1 555-1234"))
    }

    @Test fun search() {
        assertEquals("cafe", "Café ".searchKey)
        val a = ArtistProfile(id = "1", name = "DJ Lo", city = "Washington", genres = listOf("House"), minPrice = 300.0)
        val b = ArtistProfile(id = "2", name = "Band", city = "Austin", genres = listOf("Rock"), minPrice = 100.0)
        assertEquals(listOf("1"), ArtistSearch.filter(listOf(a, b), text = "house").map { it.id })
        assertEquals(listOf("2"), ArtistSearch.filter(listOf(a, b), maxPrice = 200.0).map { it.id })
        assertEquals("https://instagram.com/djlo", Links.instagram("@djlo"))
    }
}
