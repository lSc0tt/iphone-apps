package com.loganscott.gigbook.logic

// Discover's filter: narrows the venue and artist lists (and the venue map) by price, rating, genre,
// type and size, and sorts them. Same rules as the iPhone DiscoverFilter.swift and the web discoverFilter.ts.
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.

data class DiscoverFilter(
    /** Minimum average stars (0 = any). Profiles with no reviews yet are hidden when this is set. */
    val minRating: Double = 0.0,
    /** A group's broad genre ("House") matches every genre in the group. */
    val genre: String? = null,
    /** Artists: starting price at most this (0 = any). Artists who price on request still show. */
    val maxPrice: Double = 0.0,
    /** Venues: typical pay at least this (0 = any). */
    val minPay: Double = 0.0,
    /** Artists: the type of act or service needed (DJ, photographer, security...). */
    val artistKind: ArtistKind? = null,
    /** Artists: words that have to appear in one of their services ("wedding", "2 hours"). */
    val service: String = "",
    val venueKind: VenueKind? = null,
    /** Venues: capacity at least this (0 = any). */
    val minCapacity: Int = 0,
    val sort: Sort = Sort.RECOMMENDED,
) {
    enum class Sort(val label: String) {
        RECOMMENDED("Recommended"), RATING("Highest rated"), PRICE_LOW("Price: low to high"), PRICE_HIGH("Price: high to low");

        /** Venues don't have a price; their sort is by what they pay. */
        fun label(artists: Boolean) = when {
            artists -> label
            this == PRICE_LOW -> "Pay: low to high"
            this == PRICE_HIGH -> "Pay: high to low"
            else -> label
        }
    }

    /** How many filters are on, for the badge on the filter button. Sort doesn't count. */
    fun activeCount(artists: Boolean): Int {
        var n = (if (minRating > 0) 1 else 0) + (if (genre != null) 1 else 0)
        n += if (artists) (if (maxPrice > 0) 1 else 0) + (if (artistKind != null) 1 else 0) + (if (service.isBlank()) 0 else 1)
        else (if (minPay > 0) 1 else 0) + (if (venueKind != null) 1 else 0) + (if (minCapacity > 0) 1 else 0)
        return n
    }

    val needsRatings get() = minRating > 0 || sort == Sort.RATING

    private fun genreMatches(genres: List<String>): Boolean {
        val g = genre ?: return true
        val wanted = Genres.matching(g).toSet()
        return genres.any { it in wanted }
    }

    private fun ratingOK(id: String, ratings: Map<String, RatingSummary>): Boolean {
        if (minRating <= 0) return true
        val r = ratings[id] ?: return false
        return r.count > 0 && r.average + 0.0001 >= minRating
    }

    /** Average stars, with unrated profiles last; ties go to the one with more reviews. */
    private fun rank(id: String, ratings: Map<String, RatingSummary>): Double {
        val r = ratings[id] ?: return -1.0
        return if (r.count > 0) r.average + minOf(r.count, 999) / 1_000_000.0 else -1.0
    }

    /** `artists` already searched and ordered (ArtistSearch.filter); keeps that order for Recommended. */
    fun apply(artists: List<ArtistProfile>, ratings: Map<String, RatingSummary> = emptyMap()): List<ArtistProfile> {
        val words = service.searchKey.split(" ").filter { it.isNotEmpty() }
        val kept = artists.filter { a ->
            if (artistKind != null && artistKind !in a.roles) return@filter false
            if (maxPrice > 0 && a.minPrice > maxPrice) return@filter false
            if (!genreMatches(a.genres)) return@filter false
            if (words.isNotEmpty()) {
                val services = a.services.joinToString(" ") { "${it.name} ${it.details}" }.searchKey
                if (!words.all { services.contains(it) }) return@filter false
            }
            ratingOK(a.id, ratings)
        }
        // sortedBy is stable, so equal profiles keep their search order.
        return when (sort) {
            Sort.RECOMMENDED -> kept
            Sort.RATING -> kept.sortedByDescending { rank(it.id, ratings) }
            // "Ask for price" (0) goes last either way.
            Sort.PRICE_LOW -> kept.sortedBy { if (it.minPrice == 0.0) Double.POSITIVE_INFINITY else it.minPrice }
            Sort.PRICE_HIGH -> kept.sortedByDescending { it.minPrice }
        }
    }

    fun applyVenues(venues: List<VenueProfile>, ratings: Map<String, RatingSummary> = emptyMap()): List<VenueProfile> {
        val kept = venues.filter { v ->
            if (venueKind != null && v.kind != venueKind) return@filter false
            if (minCapacity > 0 && v.capacity < minCapacity) return@filter false
            if (minPay > 0 && (pay(v.typicalPay) ?: 0.0) < minPay) return@filter false
            if (!genreMatches(v.genres)) return@filter false
            ratingOK(v.id, ratings)
        }
        return when (sort) {
            Sort.RECOMMENDED -> kept
            Sort.RATING -> kept.sortedByDescending { rank(it.id, ratings) }
            Sort.PRICE_LOW -> kept.sortedBy { pay(it.typicalPay) ?: Double.POSITIVE_INFINITY }
            Sort.PRICE_HIGH -> kept.sortedByDescending { pay(it.typicalPay) ?: 0.0 }
        }
    }

    companion object {
        val ratingChoices = listOf(0.0, 3.0, 4.0, 4.5)
        val priceChoices = listOf(0.0, 100.0, 200.0, 300.0, 500.0, 750.0, 1000.0, 2000.0)
        val payChoices = listOf(0.0, 100.0, 200.0, 300.0, 500.0, 1000.0)
        val capacityChoices = listOf(0, 50, 100, 250, 500, 1000)

        /** The most a venue's free-text "typical pay" mentions, in dollars: "$200-400 + bar tab" -> 400,
         *  "$1.5k" -> 1500. Null when it has no number. */
        fun pay(text: String): Double? {
            var best: Double? = null
            Regex("""(\d[\d.]*)(k?)""").findAll(text.lowercase().replace(",", "")).forEach { m ->
                val v = (m.groupValues[1].toDoubleOrNull() ?: 0.0) * if (m.groupValues[2].isNotEmpty()) 1000 else 1
                best = maxOf(best ?: 0.0, v)
            }
            return best
        }

        /** Average rating of every profile that has reviews, from a batch of reviews. */
        fun ratingsBySubject(reviews: List<Review>): Map<String, RatingSummary> =
            reviews.groupBy { it.subject }.mapValues { RatingSummary(it.value) }
    }
}
