package com.loganscott.gigbook.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import kotlinx.coroutines.launch

// An artist's music ("Your music"): MP3s and WAVs they upload, and links to their tracks elsewhere.
// Photos and videos go in posts instead. A port of MusicViews.swift.

/** The round icon for a track: play/pause for an uploaded file, the link's site otherwise. */
@Composable
private fun TrackIcon(track: Track, playing: Boolean = false) {
    val icon: ImageVector = when {
        track.kind == Track.Kind.FILE -> if (playing) Icons.Default.Pause else Icons.Default.PlayArrow
        Music.site(track.url) in listOf("SoundCloud", "Mixcloud", "Audiomack") -> Icons.Default.GraphicEq
        Music.site(track.url) == "YouTube" -> Icons.Default.SmartDisplay
        else -> Icons.Default.Link
    }
    Box(Modifier.size(38.dp).clip(CircleShape).background(Pink), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(20.dp), tint = OnPink)
    }
}

/** The tracks on a profile. Uploaded ones play right here, one at a time; links open in their app or the browser. */
@Composable
fun MusicList(tracks: List<Track>) {
    val context = LocalContext.current
    var playing by remember { mutableStateOf<String?>(null) }
    val player = remember { ExoPlayer.Builder(context).build() }
    DisposableEffect(player) {
        val ended = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_ENDED) playing = null }
        }
        player.addListener(ended)
        onDispose { player.removeListener(ended); player.release() }
    }
    fun toggle(t: Track) {
        if (playing == t.id) {
            player.stop(); playing = null
        } else {
            player.setMediaItem(MediaItem.fromUri(t.url)); player.prepare(); player.play(); playing = t.id
        }
    }
    Column {
        tracks.forEachIndexed { i, t ->
            val isPlaying = playing == t.id
            Row(
                Modifier.fillMaxWidth().clickable { if (t.kind == Track.Kind.FILE) toggle(t) else open(context, t.url) }
                    .semantics(mergeDescendants = true) {
                        contentDescription = if (t.kind == Track.Kind.FILE) "${if (isPlaying) "Pause" else "Play"} ${t.shownTitle}"
                        else "Open ${t.shownTitle} on ${t.sourceLabel}"
                    }
                    .padding(vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                TrackIcon(t, isPlaying)
                Column(Modifier.weight(1f)) {
                    Text(t.shownTitle, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyMedium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(t.detail, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall, color = TextSecondary)
                }
                if (t.kind == Track.Kind.LINK) Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(16.dp), tint = TextSecondary)
            }
            if (i < tracks.lastIndex) HorizontalDivider(Modifier.padding(start = 50.dp), color = BorderLine)
        }
    }
}

/**
 * The "Your music" section of the artist profile editor. Files upload as soon as they're picked;
 * `onUploaded` reports each one so the editor can delete them again if it's cancelled.
 */
@Composable
fun MusicEditor(tracks: List<Track>, onChange: (List<Track>) -> Unit, uid: String, onBusy: (Boolean) -> Unit, onUploaded: (Track) -> Unit) {
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf<Float?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var addingLink by remember { mutableStateOf(false) }
    val current by rememberUpdatedState(tracks)
    val room = Music.MAX_TRACKS - tracks.size
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            onBusy(true)
            val problems = mutableListOf<String>()
            val files = uris.take(maxOf(0, Music.MAX_TRACKS - current.size))
            files.forEachIndexed { n, uri ->
                status = if (files.size > 1) "Uploading ${n + 1} of ${files.size}…" else "Uploading your track…"
                progress = 0f
                try {
                    val t = Uploads.track(uri, uid) { progress = it }
                    onChange(current + t)
                    onUploaded(t)
                } catch (e: Exception) {
                    problems += e.friendly
                }
            }
            status = null
            progress = null
            onBusy(false)
            if (problems.isNotEmpty()) error = problems.joinToString("\n\n")
        }
    }
    SectionTitle("Your music")
    tracks.forEachIndexed { i, t ->
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TrackIcon(t)
            Column(Modifier.weight(1f)) {
                OutlinedTextField(t.title, { s -> onChange(tracks.toMutableList().also { it[i] = t.copy(title = s.take(Music.TITLE_LENGTH)) }) },
                    Modifier.fillMaxWidth(), placeholder = { Text("Track name") }, singleLine = true)
                Footnote(t.detail)
            }
            Column {
                IconButton({ if (i > 0) onChange(tracks.toMutableList().also { val x = it.removeAt(i); it.add(i - 1, x) }) }, enabled = i > 0) {
                    Icon(Icons.Default.KeyboardArrowUp, "Move up")
                }
                IconButton({ onChange(tracks.filterIndexed { j, _ -> j != i }) }) { Icon(Icons.Default.Delete, "Remove") }
            }
        }
    }
    if (status != null) {
        Text(status!!, style = MaterialTheme.typography.bodyMedium)
        progress?.let { LinearProgressIndicator({ it }, Modifier.fillMaxWidth()) } ?: LinearProgressIndicator(Modifier.fillMaxWidth())
    } else if (room > 0) {
        TextButton({ pick.launch(arrayOf("audio/mpeg", "audio/mp3", "audio/wav", "audio/x-wav", "audio/wave", "audio/vnd.wave")) }) {
            Icon(Icons.Default.Upload, null); Text(" Upload a WAV or MP3 file")
        }
        TextButton({ addingLink = true }) { Icon(Icons.Default.Link, null); Text(" Add a link") }
    }
    Footnote("Up to ${Music.MAX_TRACKS} tracks, so venues can hear what you play. Upload a WAV or MP3 (up to ${Music.MAX_FILE_BYTES / 1_048_576} MB each) from your files, or add a link to SoundCloud, Spotify, YouTube, Bandcamp or anywhere else.")
    if (addingLink) Prompt("Add a link", "https://soundcloud.com/...", "Add", onConfirm = { text ->
        val link = Music.normalizedLink(text)
        if (link == null) error = "That doesn't look like a link. Copy it from the share button in SoundCloud, Spotify or YouTube and paste it here."
        else if (current.none { it.url == link }) onChange(current + Track(kind = Track.Kind.LINK, url = link))
    }, onDismiss = { addingLink = false })
    Notice(error, "Couldn't add everything") { error = null }
}

/** "I'm a": every role an artist does (Producer and DJ...), up to ArtistProfile.MAX_ROLES. The first one picked is their main role. */
@Composable
fun RolePicker(roles: List<ArtistKind>, onChange: (List<ArtistKind>) -> Unit) {
    val nav = LocalNav.current
    LabeledRow("I'm a", roles.joinToString(", ") { it.label }) {
        nav.push {
            var picked by remember { mutableStateOf(roles) }
            fun row(k: ArtistKind): @Composable () -> Unit = {
                val i = picked.indexOf(k)
                Row(Modifier.fillMaxWidth().clickable {
                    picked = when {
                        i >= 0 -> if (picked.size > 1) picked - k else picked  // keep at least one role
                        picked.size < ArtistProfile.MAX_ROLES -> picked + k
                        else -> picked
                    }
                    onChange(picked)
                }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(k.label, Modifier.weight(1f))
                    if (i == 0 && picked.size > 1) Footnote("Main")
                    if (i >= 0) { Spacer(Modifier.width(8.dp)); Icon(Icons.Default.Check, null, tint = Pink) }
                }
            }
            Screen("What you do") { pad ->
                Column(Modifier.padding(pad).verticalScrollable()) {
                    @Composable fun header(text: String) = Text(text.uppercase(), Modifier.padding(start = 16.dp, top = 20.dp, bottom = 4.dp),
                        color = Pink, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
                    header("Performers")
                    ArtistKind.entries.filter { it.isPerformer }.forEach { row(it)() }
                    Box(Modifier.padding(horizontal = 16.dp)) {
                        Footnote("Pick everything you do, up to ${ArtistProfile.MAX_ROLES}. The first one you picked shows first on your profile.")
                    }
                    header("Crew and staff")
                    ArtistKind.entries.filter { !it.isPerformer && it != ArtistKind.OTHER }.forEach { row(it)() }
                    Spacer(Modifier.height(12.dp))
                    row(ArtistKind.OTHER)()
                }
            }
        }
    }
}
