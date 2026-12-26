package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

/** Record label accounts. The same cases as CoreTests/LabelTests.swift. */
class LabelTest {
    private fun labelBooking() = Booking(
        venueId = "L", artistId = "A", venueName = "Night Shift Records", artistName = "DJ Lo",
        venueAddress = "645 Florida Ave NW", venueContactName = "Sam", venuePhone = "555", venueEmail = "a@r.co",
        date = Instant.now().plusSeconds(86400), offer = 400.0, lastBy = "L", bookerRole = Role.LABEL, placeName = "Flash",
    )

    @Test fun labelRole() {
        assertEquals("labels", Role.LABEL.profileCollection)
        assertTrue(Role.LABEL.hasProfile)
        assertTrue(Role.LABEL.books)
        assertTrue(Role.VENUE.books)
        assertFalse(Role.ARTIST.books)
        assertEquals(Role.LABEL, Role.of("label"))
        assertTrue(PayRules.canPay(Role.LABEL))
        assertFalse(PayRules.getsPaid(Role.LABEL))
        assertEquals(listOf(PostKind.UPDATE), PostKind.allowed(Role.LABEL))
    }

    @Test fun labelProfileProblemsAndPrepared() {
        assertEquals(3, LabelProfile().problems.size)
        val l = LabelProfile(name = "Night Shift", city = "Washington", email = "demos@nightshift.co",
            roster = listOf("DJ Lo", " dj lo ", "", "Mara"))
        assertEquals(emptyList<String>(), l.problems)
        val p = l.prepared("L")
        assertEquals("L", p.id)
        assertEquals(listOf("DJ Lo", "Mara"), p.roster)
    }

    @Test fun demoMessage() {
        assertEquals(1, Demo.problems("not a link").size)
        assertEquals(emptyList<String>(), Demo.problems("soundcloud.com/lo/demo"))
        assertEquals("Demo: Night Drive\nhttps://soundcloud.com/lo/demo\n\nThanks for listening",
            Demo.message("Night Drive", "soundcloud.com/lo/demo", "Thanks for listening"))
    }

    @Test fun labelBookingGoesInTheTrackerAtTheShowsPlace() {
        val b = labelBooking()
        assertTrue(b.byLabel)
        assertEquals("Flash", b.whereName)
        assertEquals("Flash (Night Shift Records)", GigImport(b).venue)
        assertEquals("Sam", GigImport(b).contactName)
        val text = GigAgreement.text(b, null, { "$${it.toInt()}" })
        assertTrue(text.contains("DJ Lo for Night Shift Records at Flash"))
        assertTrue(text.contains("Where: Flash, 645 Florida Ave NW"))
        assertTrue(text.contains("the label covers the service fee"))
        assertTrue(text.contains("Label contact: Sam"))
        assertEquals(Role.LABEL, Review.make(b, "L", 5, "")?.reviewerRole)
    }

    @Test fun venueBookingIsUnchanged() {
        val b = labelBooking().copy(bookerRole = null, placeName = null)
        assertFalse(b.byLabel)
        assertEquals("Night Shift Records", b.whereName)
        assertEquals("Night Shift Records", GigImport(b).venue)
    }

    @Test fun labelSearch() {
        val a = LabelProfile(id = "a", name = "Night Shift", city = "Washington", genres = listOf("Techno"), roster = listOf("Mara"), acceptingDemos = false)
        val b = LabelProfile(id = "b", name = "Low Tide", city = "Baltimore", genres = listOf("House"))
        assertEquals(listOf("a"), LabelSearch.filter(listOf(a, b), text = "mara").map { it.id })
        assertEquals(listOf("b"), LabelSearch.filter(listOf(a, b), demosOnly = true).map { it.id })
        assertEquals("a", LabelSearch.filter(listOf(b, a), city = "Washington").first().id)
        assertEquals(listOf("a"), LabelSearch.filter(listOf(a, b), blocked = setOf("b")).map { it.id })
    }
}
