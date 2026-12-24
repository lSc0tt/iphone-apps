package com.loganscott.gigbook.logic

import kotlin.math.*

/**
 * Map math for Discover's venue map: distances, Web Mercator tile coordinates, how wide "Search this
 * area" looks, and leaving out Google places that are already Artist Sphere venues. The same as
 * src/logic/maps.ts on the web.
 */
object MapMath {
    private const val EARTH_MILES = 3958.8

    /** Straight-line miles between two points. */
    fun milesBetween(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val h = sin(dLat / 2).pow(2) + cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2).pow(2)
        return 2 * EARTH_MILES * asin(min(1.0, sqrt(h)))
    }

    /** The radius for a Nearby Search from the center to the nearer screen edge, 0.5 to 30 miles. */
    fun searchRadiusMiles(lat: Double, lon: Double, north: Double, east: Double): Double {
        val toEdge = min(milesBetween(lat, lon, north, lon), milesBetween(lat, lon, lat, east))
        return (round(toEdge * 10) / 10).coerceIn(0.5, 30.0)
    }

    /** A longitude brought back into -180...180. */
    fun wrapLon(lon: Double): Double = ((((lon + 180) % 360) + 360) % 360) - 180

    // Web Mercator, in "world" units where the whole world is 0...1 across and down.
    private const val MAX_LAT = 85.05112878

    fun worldX(lon: Double) = (lon + 180) / 360
    fun worldY(lat: Double): Double {
        val s = sin(Math.toRadians(lat.coerceIn(-MAX_LAT, MAX_LAT)))
        return 0.5 - ln((1 + s) / (1 - s)) / (4 * PI)
    }
    fun lonOf(worldX: Double) = worldX * 360 - 180
    fun latOf(worldY: Double) = Math.toDegrees(atan(sinh(PI * (1 - 2 * worldY))))

    private fun nameKey(s: String) = s.lowercase().removePrefix("the ").filter { it.isLetterOrDigit() }

    /** A Google place and an Artist Sphere venue are the same spot (within a tenth of a mile, one name inside the other). */
    fun sameSpot(name: String, lat: Double, lon: Double, v: VenueProfile): Boolean {
        val la = v.latitude ?: return false
        val lo = v.longitude ?: return false
        val key = nameKey(name)
        val k = nameKey(v.name)
        return key.isNotEmpty() && k.isNotEmpty() && (key.contains(k) || k.contains(key)) && milesBetween(la, lo, lat, lon) < 0.1
    }

    /** The Google place for an unclaimed venue page: the same name (one inside the other, at least 4
     *  letters) within about 1 km, nearest first. Its address-based spot can be a few hundred metres off
     *  Google's, so the 160 m rule misses it. Same as the iPhone's googlePlace(for:). */
    fun <P> googleTwin(v: VenueProfile, google: List<P>, name: (P) -> String, lat: (P) -> Double, lon: (P) -> Double): P? {
        val la = v.latitude ?: return null
        val lo = v.longitude ?: return null
        val vk = nameKey(v.name)
        if (vk.length < 4) return google.firstOrNull { sameSpot(name(it), lat(it), lon(it), v) }
        return google.filter { abs(lat(it) - la) < 0.01 && abs(lon(it) - lo) < 0.013 }
            .filter { val k = nameKey(name(it)); k.length >= 4 && (k.contains(vk) || vk.contains(k)) }
            .map { it to milesBetween(la, lo, lat(it), lon(it)) }
            .filter { it.second < 0.62 }
            .minByOrNull { it.second }?.first
    }

    /** Google places that aren't already Artist Sphere venues (within a tenth of a mile, one name inside the other). */
    fun <P> withoutListed(google: List<P>, venues: List<VenueProfile>, name: (P) -> String, lat: (P) -> Double, lon: (P) -> Double): List<P> {
        val listed = venues.mapNotNull { v -> if (v.latitude != null && v.longitude != null) Triple(nameKey(v.name), v.latitude, v.longitude) else null }
        return google.filter { p ->
            val key = nameKey(name(p))
            listed.none { (k, la, lo) -> key.isNotEmpty() && k.isNotEmpty() && (key.contains(k) || k.contains(key)) && milesBetween(la, lo, lat(p), lon(p)) < 0.1 }
        }
    }
}
