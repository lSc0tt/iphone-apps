package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import org.junit.Assert.*
import org.junit.Test

/** Discover's filter. The same cases as CoreTests/DiscoverFilterTests.swift and the web discoverFilter.test.ts. */
class DiscoverFilterTest {
    private fun artist(id: String, kind: ArtistKind, price: Double, genres: List<String>, service: String = "Set") =
        ArtistProfile(id = id, name = id, kind = kind, city = "Chicago", genres = genres, services = listOf(Service(name = service, price = price))).prepared(id)

    private fun review(subject: String, stars: Int) = Review("r_$subject$stars", "b$subject$stars", "r", Role.VENUE, "R", subject, stars)

    @Test fun artistFilters() {
        val list = listOf(
            artist("dj", ArtistKind.DJ, 300.0, listOf("Tech house")),
            artist("band", ArtistKind.BAND, 900.0, listOf("Rock"), "Wedding reception, 3 hours"),
            artist("photo", ArtistKind.PHOTOGRAPHER, 0.0, emptyList()),
        )
        assertEquals(listOf("dj"), DiscoverFilter(genre = "House").apply(list).map { it.id })
        assertEquals(listOf("dj", "photo"), DiscoverFilter(maxPrice = 500.0).apply(list).map { it.id })
        assertEquals(listOf("band"), DiscoverFilter(service = "wedding").apply(list).map { it.id })
        val f = DiscoverFilter(artistKind = ArtistKind.PHOTOGRAPHER)
        assertEquals(listOf("photo"), f.apply(list).map { it.id })
        assertEquals(1, f.activeCount(artists = true))
        assertEquals(listOf("dj", "band", "photo"), DiscoverFilter(sort = DiscoverFilter.Sort.PRICE_LOW).apply(list).map { it.id })
    }

    @Test fun ratingFilterAndSort() {
        val list = listOf("a", "b", "c").map { artist(it, ArtistKind.DJ, 100.0, listOf("House")) }
        val ratings = DiscoverFilter.ratingsBySubject(listOf(review("a", 3), review("b", 5), review("b", 4)))
        assertEquals(listOf("b"), DiscoverFilter(minRating = 4.0).apply(list, ratings).map { it.id })
        assertEquals(listOf("b", "a", "c"), DiscoverFilter(sort = DiscoverFilter.Sort.RATING).apply(list, ratings).map { it.id })
    }

    @Test fun venueFilters() {
        val big = VenueProfile(id = "big", name = "Big", kind = VenueKind.CLUB, city = "Chicago", capacity = 800, typicalPay = "$500-1.2k + drinks")
        val small = VenueProfile(id = "small", name = "Small", kind = VenueKind.BAR, city = "Chicago", capacity = 60, typicalPay = "Door split")
        assertEquals(listOf("big"), DiscoverFilter(minCapacity = 250).applyVenues(listOf(big, small)).map { it.id })
        assertEquals(listOf("big"), DiscoverFilter(minPay = 1000.0).applyVenues(listOf(big, small)).map { it.id })
        assertEquals(400.0, DiscoverFilter.pay("$200-400 + bar tab")!!, 0.0)
        assertNull(DiscoverFilter.pay("Door split"))
    }
}
