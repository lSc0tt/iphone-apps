package com.loganscott.gigbook.data

import com.google.firebase.appcheck.FirebaseAppCheck
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** A place picked from Google Maps search. */
data class Place(val name: String, val address: String, val city: String = "", val latitude: Double, val longitude: Double)

/** A venue, bar, club or theater on Google Maps (not necessarily on Artist Sphere). */
data class NearbyPlace(
    val id: String,
    val name: String,
    val address: String,
    /** Google's word for it: "Live Music Venue", "Bar", "Night Club"... */
    val type: String,
    val latitude: Double,
    val longitude: Double,
    /** Opens the place in Google Maps (directions, hours, photos). */
    val mapsURL: String,
)

/**
 * Venue and address search, music venues near a spot, driving distance and the map pictures, with
 * Google Maps. The Google key never comes to the phone: these go through the placesSearch,
 * placesNearby and drivingMiles Cloud Functions and the mapTiles function
 * (firebase/functions/places.js), which add it on the server, check App Check and rate-limit.
 */
object Places {
    /** Where the map tiles come from (a Hosting rewrite to the mapTiles function). */
    const val TILES = "https://artistsphere.app/api/maptiles"

    /** Places matching a name or address. With `near` (latitude, longitude), ones around there come first. */
    suspend fun search(query: String, near: Pair<Double, Double>? = null): List<Place> {
        val q = query.trim()
        if (q.length < 2) return emptyList()
        val args = buildMap<String, Any?> {
            put("query", q.take(200))
            if (near != null) put("near", mapOf("latitude" to near.first, "longitude" to near.second))
        }
        val d = Backend.call("placesSearch", args, "Map search isn't reachable right now. Check your connection.")
        return (d["places"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull {
            val lat = (it["latitude"] as? Number)?.toDouble() ?: return@mapNotNull null
            val lon = (it["longitude"] as? Number)?.toDouble() ?: return@mapNotNull null
            Place(it["name"] as? String ?: "", it["address"] as? String ?: "", it["city"] as? String ?: "", lat, lon)
        }
    }

    /** Music venues, bars, clubs and theaters within `radiusMiles` (0.5 to 30) of a spot, most popular first. */
    suspend fun nearby(lat: Double, lon: Double, radiusMiles: Double): List<NearbyPlace> {
        val d = Backend.call("placesNearby", mapOf(
            "center" to mapOf("latitude" to lat, "longitude" to lon),
            "radiusMiles" to radiusMiles,
        ), "Map search isn't reachable right now. Check your connection.")
        return (d["places"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull {
            NearbyPlace(
                id = it["id"] as? String ?: "",
                name = it["name"] as? String ?: "",
                address = it["address"] as? String ?: "",
                type = it["type"] as? String ?: "",
                latitude = (it["latitude"] as? Number)?.toDouble() ?: return@mapNotNull null,
                longitude = (it["longitude"] as? Number)?.toDouble() ?: return@mapNotNull null,
                mapsURL = it["mapsURL"] as? String ?: "",
            )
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

    /**
     * The headers that prove a tile request is from a signed-in person in the real app: a Firebase ID
     * token and an App Check token. Both last about an hour; the SDKs refresh them when needed.
     */
    suspend fun tileHeaders(): Map<String, String> {
        val user = Backend.auth.currentUser ?: throw MarketError("Sign in to see the map.")
        val id = user.getIdToken(false).await().token ?: throw MarketError("Sign in to see the map.")
        val check = FirebaseAppCheck.getInstance().getAppCheckToken(false).await().token
        return mapOf("Authorization" to "Bearer $id", "X-Firebase-AppCheck" to check)
    }

    /** Google's data credit for the area on screen ("Map data ©2026 Google"), shown under the map. */
    suspend fun attribution(zoom: Int, north: Double, south: Double, east: Double, west: Double): String {
        val headers = tileHeaders()
        return withContext(Dispatchers.IO) {
            val q = "zoom=${zoom.coerceIn(0, 22)}&north=${north.coerceIn(-89.9, 89.9)}&south=${south.coerceIn(-89.9, 89.9)}" +
                "&east=${east.coerceIn(-180.0, 180.0)}&west=${west.coerceIn(-180.0, 180.0)}"
            val c = URL("$TILES/viewport?$q").openConnection() as HttpURLConnection
            try {
                c.connectTimeout = 8000
                c.readTimeout = 8000
                headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                if (c.responseCode != 200) return@withContext ""
                JSONObject(c.inputStream.bufferedReader().readText()).optString("copyright", "")
            } finally {
                c.disconnect()
            }
        }
    }
}
