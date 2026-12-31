package com.loganscott.gigbook

import com.loganscott.gigbook.logic.*
import org.junit.Assert.*
import org.junit.Test

/** Your music and several roles: the same cases as CoreTests/MarketTests.swift. */
class MusicRolesTest {
    @Test fun musicLinksAreCleanedUp() {
        assertEquals("https://soundcloud.com/dj/set", Music.normalizedLink(" soundcloud.com/dj/set "))
        assertEquals("https://youtu.be/x", Music.normalizedLink("http://youtu.be/x"))
        assertNull(Music.normalizedLink("my track"))
        assertNull(Music.normalizedLink("nodot"))
        assertEquals("Spotify", Music.site("https://open.spotify.com/track/1"))
        assertEquals("example.com", Music.site("https://www.example.com/a"))
    }

    @Test fun trackFileTypeAndTitle() {
        val u = "https://firebasestorage.googleapis.com/v0/b/x/o/portfolio%2Fu%2Fabc.wav?alt=media&token=t"
        assertEquals("wav", Music.fileExtension(u))
        assertNull(Music.fileExtension("song.flac"))
        assertEquals("WAV", Track(kind = Track.Kind.FILE, url = u).sourceLabel)
        assertEquals("late night mix", Music.titleFromFileName("late_night_mix.mp3"))
    }

    @Test fun preparedTracksDropEmptyAndClip() {
        assertNull(Music.prepared(listOf(Track(url = ""))))
        val many = (0 until 12).map { Track(kind = Track.Kind.LINK, url = "https://x/$it", title = "t".repeat(200), seconds = 5) }
        val p = Music.prepared(many)!!
        assertEquals(Music.MAX_TRACKS, p.size)
        assertEquals(Music.TITLE_LENGTH, p[0].title.length)
        assertEquals(0, p[0].seconds)
    }

    @Test fun removedTracksAreOnlyUploadedFiles() {
        val file = Track(kind = Track.Kind.FILE, url = "f.mp3")
        val link = Track(kind = Track.Kind.LINK, url = "https://x")
        assertEquals(listOf(file), Music.removed(listOf(file, link), emptyList()))
        assertEquals(emptyList<Track>(), Music.removed(listOf(file), listOf(file)))
    }

    @Test fun artistsCanHaveSeveralRoles() {
        var a = ArtistProfile(kind = ArtistKind.PRODUCER)
        assertEquals(listOf(ArtistKind.PRODUCER), a.roles) // saved before roles existed
        a = a.withRoles(listOf(ArtistKind.PRODUCER, ArtistKind.DJ, ArtistKind.PRODUCER))
        assertEquals(listOf(ArtistKind.PRODUCER, ArtistKind.DJ), a.roles)
        assertEquals(ArtistKind.PRODUCER, a.kind)
        assertEquals("Producer, DJ", a.rolesLabel)
        var crew = ArtistProfile().withRoles(listOf(ArtistKind.PHOTOGRAPHER))
        assertFalse(crew.isPerformer)
        crew = crew.withRoles(listOf(ArtistKind.PHOTOGRAPHER, ArtistKind.DJ))
        assertTrue(crew.isPerformer)
        a = a.copy(published = true)
        assertEquals(1, ArtistSearch.filter(listOf(a), kind = ArtistKind.DJ).size)
        assertEquals(0, ArtistSearch.filter(listOf(a), kind = ArtistKind.BAND).size)
        // Saving keeps at most six, main one first.
        val all = ArtistProfile().withRoles(ArtistKind.entries.toList()).prepared("u")
        assertEquals(ArtistProfile.MAX_ROLES, all.roles.size)
        assertEquals(all.roles.first(), all.kind)
    }
}
