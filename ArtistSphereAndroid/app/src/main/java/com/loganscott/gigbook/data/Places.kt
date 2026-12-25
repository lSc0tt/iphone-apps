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

/** What the venue map's tapped-pin card shows about a place on Google Maps (placeDetails in
 *  firebase/functions/places.js). Photo links carry no API key. Same as the iPhone PlaceDetails. */
data class PlaceDetails(
    val name: String = "", val type: String = "", val address: String = "", val phone: String = "", val website: String = "",
    val mapsURL: String = "", val rating: Double? = null, val ratingCount: Int = 0, val price: String = "",
    val openNow: Boolean? = null, val hours: List<String> = emptyList(), val about: String = "", val whatPeopleSay: String = "",
    /** Kinds of music, worked out from Google's summaries and reviews. */
    val music: List<String> = emptyList(),
    /** Who plays there ("Live bands", "DJs", ...), and what the DJs play, worked out the same way. */
    val performers: List<String> = emptyList(), val djStyles: List<String> = emptyList(),
    val reviews: List<Review> = emptyList(),
    /** The place's main photo (the first one on its Google listing). */
    val photos: List<Photo> = emptyList(),
) {
    data class Photo(val url: String, val by: String)
    data class Review(val author: String, val rating: Int?, val whenText: String, val text: String)

    /** Today's line of the weekly hours ("Friday: 5 PM – 2 AM"), without the day. */
    val hoursToday: String?
        get() {
            val day = java.time.LocalDate.now().dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale.US)
            return hours.firstOrNull { it.startsWith(day) }?.substringAfter(":")?.trim()
        }
}

private object MapMathWrap {
    fun lon(l: Double): Double {
        var x = l % 360
        if (x > 180) x -= 360 else if (x < -180) x += 360
        return x
    }
}

/**
 * Venue and address search, music venues near a spot, driving distance and the map pictures, with
 * Google Maps. The Google key never comes to the phone: these go through the placesSearch,
 * placesNearby and drivingMiles Cloud Functions and the mapTiles function
 * (firebase/functions/places.js), which add it on the server, check App Check and rate-limit.
 */
object Places {
    /** Where the map tiles come from (a Hosting rewrite to the mapTiles function). */
    const val TILES = "https://artistsphere.app/api/maptiles"
    /** Black, with streets and names, roads in hot pink, no businesses (TILE_STYLES in places.js), like the iPhone. */
    const val STYLE = "venues"
    /** Bumped with the iPhone's GoogleTiles.version when TILE_STYLES changes, so old map squares aren't reused. */
    const val STYLE_VERSION = 4

    fun tileURL(z: Int, x: Int, y: Int) = "$TILES/$z/$x/$y?style=$STYLE&v=$STYLE_VERSION"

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

    /** Every bar, club, music venue, theater and event space in a map area (up to about a big city
     *  across), through the placesInArea function, which searches the area as a grid of squares at once. */
    suspend fun inArea(north: Double, south: Double, east: Double, west: Double): List<NearbyPlace> {
        val d = Backend.call("placesInArea", mapOf(
            "north" to north.coerceIn(-85.0, 85.0), "south" to south.coerceIn(-85.0, 85.0),
            "east" to MapMathWrap.lon(east), "west" to MapMathWrap.lon(west),
        ), "Couldn't load bars and clubs here. Check your connection.")
        return (d["places"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull {
            val id = it["id"] as? String
            if (id.isNullOrEmpty()) return@mapNotNull null
            NearbyPlace(
                id = id,
                name = it["name"] as? String ?: "",
                address = it["address"] as? String ?: "",
                type = it["type"] as? String ?: "",
                latitude = (it["latitude"] as? Number)?.toDouble() ?: return@mapNotNull null,
                longitude = (it["longitude"] as? Number)?.toDouble() ?: return@mapNotNull null,
                mapsURL = it["mapsURL"] as? String ?: "",
            )
        }
    }

    /** What the venue map's tapped-pin card shows about a Google place, from the placeDetails function. */
    suspend fun details(id: String) = cachedDetails("id", id)

    /** For an unclaimed venue page: the server finds its Google place (once) and returns its details. */
    suspend fun detailsForVenue(venueId: String) = cachedDetails("venueId", venueId)

    /** A card loaded in the last half hour, so opening it again shows at once (null if not). */
    fun detailsSaved(id: String?, venueId: String?): PlaceDetails? = when {
        id != null -> saved("id:$id")
        venueId != null -> saved("venueId:$venueId")
        else -> null
    }

    /** Cards loaded this session, in memory only, for half an hour. */
    private val detailsCache = java.util.concurrent.ConcurrentHashMap<String, Pair<PlaceDetails, Long>>()

    private fun saved(key: String): PlaceDetails? =
        detailsCache[key]?.takeIf { System.currentTimeMillis() - it.second < 30 * 60 * 1000L }?.first

    private suspend fun cachedDetails(kind: String, value: String): PlaceDetails {
        val key = "$kind:$value"
        saved(key)?.let { return it }
        val d = details(mapOf(kind to value))
        detailsCache[key] = d to System.currentTimeMillis()
        if (detailsCache.size > 200) detailsCache.entries.minByOrNull { it.value.second }?.let { detailsCache.remove(it.key) }
        return d
    }

    /** From the map's server (mapTiles' /details, the same as placeDetails), which is always running,
     *  so the card never waits a few seconds for a server to start. Signed in like the map squares. */
    private suspend fun details(args: Map<String, String>): PlaceDetails {
        val headers = tileHeaders()
        val d: Map<String, Any?> = withContext(Dispatchers.IO) {
            val q = args.entries.joinToString("&") { (k, v) -> "$k=" + java.net.URLEncoder.encode(v, "UTF-8") }
            val c = URL("$TILES/details?$q").openConnection() as HttpURLConnection
            try {
                c.connectTimeout = 10000
                c.readTimeout = 20000
                headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
                val code = try { c.responseCode } catch (e: java.io.IOException) { throw MarketError("Couldn't load this place. Check your connection.") }
                val body = (if (code == 200) c.inputStream else c.errorStream)?.bufferedReader()?.readText().orEmpty()
                val json = runCatching { JSONObject(body) }.getOrNull() ?: JSONObject()
                if (code != 200) throw MarketError(json.optString("error").ifEmpty { "Couldn't load this place. Check your connection." })
                jsonToMap(json)
            } finally {
                c.disconnect()
            }
        }
        fun s(k: String) = d[k] as? String ?: ""
        fun list(k: String) = (d[k] as? List<*>).orEmpty().filterIsInstance<String>()
        return PlaceDetails(
            name = s("name"), type = s("type"), address = s("address"), phone = s("phone"), website = s("website"),
            mapsURL = s("mapsURL"), rating = (d["rating"] as? Number)?.toDouble(), ratingCount = (d["ratingCount"] as? Number)?.toInt() ?: 0,
            price = s("price"), openNow = d["openNow"] as? Boolean, hours = list("hours"), about = s("about"),
            whatPeopleSay = s("whatPeopleSay"), music = list("music"), performers = list("performers"), djStyles = list("djStyles"),
            reviews = (d["reviews"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull { r ->
                val text = r["text"] as? String
                if (text.isNullOrEmpty()) null
                else PlaceDetails.Review(r["author"] as? String ?: "A Google user", (r["rating"] as? Number)?.toInt(), r["when"] as? String ?: "", text)
            },
            photos = (d["photos"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull { p ->
                (p["url"] as? String)?.takeIf { it.startsWith("https://") }?.let { PlaceDetails.Photo(it, p["by"] as? String ?: "") }
            },
        )
    }

    /** A JSON object as the same maps and lists the Firebase callables return (null for JSON null). */
    private fun jsonToMap(o: JSONObject): Map<String, Any?> = o.keys().asSequence().associateWith { k -> jsonValue(o.opt(k)) }

    private fun jsonValue(v: Any?): Any? = when (v) {
        null, JSONObject.NULL -> null
        is JSONObject -> jsonToMap(v)
        is org.json.JSONArray -> (0 until v.length()).map { jsonValue(v.opt(it)) }
        else -> v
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
            val q = "style=$STYLE&zoom=${zoom.coerceIn(0, 22)}&north=${north.coerceIn(-89.9, 89.9)}&south=${south.coerceIn(-89.9, 89.9)}" +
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
