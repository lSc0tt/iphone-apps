package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import org.junit.Assert.*
import org.junit.Test

/** The same numbers as the web's "Maps" tests (ArtistSphereWeb/test/logic.test.ts). */
class MapsTest {
    @Test fun milesBetween() {
        assertEquals(160.3, MapMath.milesBetween(36.1627, -86.7816, 35.9606, -83.9207), 0.5)
        assertEquals(0.0, MapMath.milesBetween(10.0, 10.0, 10.0, 10.0), 0.0)
    }

    @Test fun searchRadiusStaysWithinTheServersLimits() {
        assertEquals(2.8, MapMath.searchRadiusMiles(36.16, -86.78, 36.2, -86.73), 0.05)
        assertEquals(0.5, MapMath.searchRadiusMiles(36.16, -86.78, 36.1601, -86.7799), 0.0)
        assertEquals(30.0, MapMath.searchRadiusMiles(36.16, -86.78, 40.0, -80.0), 0.0)
    }

    @Test fun wrapsLongitudes() {
        assertEquals(-170.0, MapMath.wrapLon(190.0), 1e-9)
        assertEquals(170.0, MapMath.wrapLon(-190.0), 1e-9)
    }

    @Test fun mercatorRoundTrips() {
        assertEquals(0.5, MapMath.worldX(0.0), 1e-12)
        assertEquals(0.5, MapMath.worldY(0.0), 1e-12)
        assertEquals(36.1627, MapMath.latOf(MapMath.worldY(36.1627)), 1e-9)
        assertEquals(-86.7816, MapMath.lonOf(MapMath.worldX(-86.7816)), 1e-9)
    }

    @Test fun leavesOutGooglePlacesThatAreAlreadyArtistSphereVenues() {
        data class G(val name: String, val lat: Double, val lon: Double)
        val venues = listOf(VenueProfile(name = "The Basement East", latitude = 36.1785, longitude = -86.7548), VenueProfile(name = "No pin"))
        val google = listOf(G("Basement East", 36.1786, -86.7549), G("Basement East", 36.3, -86.7549), G("Ryman Auditorium", 36.1613, -86.7785))
        assertEquals(listOf(36.3, 36.1613), MapMath.withoutListed(google, venues, { it.name }, { it.lat }, { it.lon }).map { it.lat })
    }
}
