package com.loganscott.gigbook.data

/** A town or city from Google Maps: "Nashville" in "TN, USA". */
data class City(val name: String, val region: String)

/**
 * Town and city search for an artist's or fan's location, through the citySearch Cloud Function
 * (firebase/functions/places.js), which keeps the Google key on the server. Only cities come back,
 * never street addresses or coordinates, so artists and fans never share where they live.
 */
object Cities {
    suspend fun search(query: String): List<City> {
        val q = query.trim()
        if (q.length < 2) return emptyList()
        val d = Backend.call("citySearch", mapOf("query" to q.take(100)), "City search isn't reachable right now. Check your connection.")
        return (d["cities"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>().mapNotNull {
            val name = (it["name"] as? String)?.takeIf { n -> n.isNotBlank() } ?: return@mapNotNull null
            City(name.take(80), (it["region"] as? String).orEmpty())
        }
    }
}
