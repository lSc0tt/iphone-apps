package com.loganscott.gigbook.data

/** A place picked from Google Maps search. */
data class Place(val name: String, val address: String, val city: String = "", val latitude: Double, val longitude: Double)

/**
 * Venue and address search, and driving distance, with Google Maps. The Google key never comes to
 * the phone: these go through the placesSearch and drivingMiles Cloud Functions
 * (firebase/functions/places.js), which add it on the server, check App Check and rate-limit.
 */
object Places {
    suspend fun search(query: String): List<Place> {
        val q = query.trim()
        if (q.length < 2) return emptyList()
        val d = Backend.call("placesSearch", mapOf("query" to q.take(200)), "Map search isn't reachable right now. Check your connection.")
        return (d["places"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull {
            val lat = (it["latitude"] as? Number)?.toDouble() ?: return@mapNotNull null
            val lon = (it["longitude"] as? Number)?.toDouble() ?: return@mapNotNull null
            Place(it["name"] as? String ?: "", it["address"] as? String ?: "", it["city"] as? String ?: "", lat, lon)
        }
    }

    /** Driving distance in miles between two points. */
    suspend fun drivingMiles(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double): Double {
        val d = Backend.call("drivingMiles", mapOf(
            "from" to mapOf("latitude" to fromLat, "longitude" to fromLon),
            "to" to mapOf("latitude" to toLat, "longitude" to toLon),
        ), "Couldn't reach Google Maps. Check your connection.")
        return (d["miles"] as? Number)?.toDouble() ?: throw MarketError("No driving route found.")
    }
}
