package com.loganscott.gigbook.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.media3.common.MediaItem
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import coil3.compose.AsyncImage
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.loganscott.gigbook.data.*
import com.loganscott.gigbook.logic.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// MARK: Photos and videos

/** A square thumbnail; videos get a play badge with their length. */
@Composable
fun WorkThumb(item: PortfolioItem, size: Dp = 120.dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(10.dp)).background(PinkSoft), contentAlignment = Alignment.BottomStart) {
        AsyncImage(item.previewURL, item.caption.ifEmpty { if (item.kind == PortfolioItem.Kind.VIDEO) "Video" else "Photo" },
            Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        if (item.kind == PortfolioItem.Kind.VIDEO) DurationBadge(item.seconds, Modifier.padding(6.dp))
    }
}

@Composable
private fun DurationBadge(seconds: Int, modifier: Modifier = Modifier) {
    Row(modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.PlayArrow, null, Modifier.size(12.dp), tint = Color.White)
        Text(Portfolio.durationLabel(seconds), color = Color.White, style = MaterialTheme.typography.labelSmall)
    }
}

/** The row of thumbnails on a profile. Tapping one opens the full-screen viewer. */
@Composable
fun PortfolioStrip(items: List<PortfolioItem>) {
    var opened by remember { mutableStateOf<Int?>(null) }
    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(items.size) { i -> Box(Modifier.clickable { opened = i }) { WorkThumb(items[i]) } }
    }
    opened?.let { MediaViewer(items, it) { opened = null } }
}

/** Swipe through photos and videos, full screen, with their captions. Videos play. */
@Composable
fun MediaViewer(items: List<PortfolioItem>, start: Int, onClose: () -> Unit) {
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        val pager = rememberPagerState(start) { items.size }
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            HorizontalPager(pager, Modifier.fillMaxSize()) { i ->
                val item = items[i]
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center) {
                    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        if (item.kind == PortfolioItem.Kind.VIDEO) VideoPlayer(item.url, playing = pager.currentPage == i)
                        else AsyncImage(item.url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                    }
                    if (item.caption.isNotEmpty()) Text(item.caption, Modifier.padding(16.dp), color = Color.White)
                    Spacer(Modifier.height(32.dp))
                }
            }
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClose) { Text("Done", color = Color.White) }
                Spacer(Modifier.weight(1f))
                if (items.size > 1) Text("${pager.currentPage + 1} of ${items.size}", Modifier.padding(end = 12.dp), color = Color.White)
            }
        }
    }
}

@Composable
private fun VideoPlayer(url: String, playing: Boolean) {
    val context = LocalContext.current
    val player = remember(url) { ExoPlayer.Builder(context).build().apply { setMediaItem(MediaItem.fromUri(url)); prepare() } }
    LaunchedEffect(playing) { player.playWhenReady = playing }
    DisposableEffect(player) { onDispose { player.release() } }
    AndroidView({ PlayerView(it).apply { this.player = player } }, Modifier.fillMaxSize())
}

/** One photo or video, or several to swipe through. Tapping opens them full screen. */
@Composable
fun PostMediaView(items: List<PortfolioItem>, height: Dp = 320.dp) {
    var viewing by remember { mutableStateOf<Int?>(null) }
    val pager = rememberPagerState { items.size }
    Box(Modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(12.dp)).background(PinkSoft)) {
        HorizontalPager(pager, Modifier.fillMaxSize()) { i ->
            val item = items[i]
            Box(Modifier.fillMaxSize().clickable { viewing = i }, contentAlignment = Alignment.Center) {
                AsyncImage(item.previewURL, if (item.kind == PortfolioItem.Kind.VIDEO) "Video" else "Photo", Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (item.kind == PortfolioItem.Kind.VIDEO) {
                    Icon(Icons.Default.PlayCircle, "Play", Modifier.size(56.dp), tint = Color.White.copy(alpha = 0.92f))
                    if (item.seconds > 0) DurationBadge(item.seconds, Modifier.align(Alignment.BottomStart).padding(8.dp))
                }
            }
        }
        if (items.size > 1) Text("${pager.currentPage + 1}/${items.size}",
            Modifier.align(Alignment.TopEnd).padding(8.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 8.dp, vertical = 3.dp),
            color = Color.White, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
    }
    viewing?.let { MediaViewer(items, it) { viewing = null } }
}

/** One square in a profile's grid: the first photo or video still, or the text or gig. */
@Composable
fun PostTile(post: Post, onClick: () -> Unit) {
    val media = post.mediaItems
    Box(Modifier.aspectRatio(1f).clip(RoundedCornerShape(2.dp)).clickable(onClick = onClick)) {
        when {
            media.isNotEmpty() -> AsyncImage(media.first().previewURL, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            post.isDated -> Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Pink, PinkDark))),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Icon(if (post.kind == PostKind.OPENING) Icons.Default.Campaign else Icons.Default.EventAvailable, null, tint = Color.White)
                Text(post.kind.label.uppercase(), color = Color.White, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.Bold)
                post.gigDate?.let { Text(it.monthDay(), color = Color.White, fontWeight = FontWeight.Bold) }
            }
            else -> Box(Modifier.fillMaxSize().background(PinkSoft).padding(8.dp)) {
                Text(post.text.ifEmpty { post.link }, style = MaterialTheme.typography.bodySmall, maxLines = 6, overflow = TextOverflow.Ellipsis)
            }
        }
        val badge = when {
            media.size > 1 -> Icons.Default.Collections
            media.firstOrNull()?.kind == PortfolioItem.Kind.VIDEO -> Icons.Default.PlayArrow
            else -> null
        }
        if (badge != null) Icon(badge, null, Modifier.align(Alignment.TopEnd).padding(6.dp).size(16.dp), tint = Color.White)
        post.place?.let {
            Text("📍 ${it.name}", Modifier.align(Alignment.BottomStart).padding(4.dp).clip(CircleShape)
                .background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 5.dp, vertical = 2.dp),
                color = Color.White, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * The "Your work" section of a profile editor. Files upload as soon as they're picked; `onUploaded`
 * reports each one so the editor can delete them again if it's cancelled.
 */
@Composable
fun PortfolioEditor(items: List<PortfolioItem>, onChange: (List<PortfolioItem>) -> Unit, uid: String, role: Role,
                    onBusy: (Boolean) -> Unit, canAdd: Boolean = true, onUploaded: (PortfolioItem) -> Unit) {
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf<Float?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val current by rememberUpdatedState(items)
    val room = Portfolio.MAX_ITEMS - items.size
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(maxOf(2, Portfolio.MAX_ITEMS))) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            onBusy(true)
            val problems = mutableListOf<String>()
            uris.take(maxOf(0, Portfolio.MAX_ITEMS - current.size)).forEachIndexed { n, uri ->
                val isVideo = Backend.context.contentResolver.getType(uri)?.startsWith("video") == true
                val what = if (isVideo) "video" else "photo"
                status = if (uris.size > 1) "Adding ${n + 1} of ${uris.size}…" else "Adding your $what…"
                progress = null
                try {
                    val item = if (isVideo) {
                        status = if (uris.size > 1) "Shrinking and uploading video ${n + 1} of ${uris.size}…" else "Shrinking and uploading your video…"
                        Uploads.video(uri, uid) { progress = it }
                    } else Uploads.photo(uri, uid)
                    onChange(current + item)
                    onUploaded(item)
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
    // canAdd is false for artists: their photos and videos go in posts now, and "Your music" holds tracks.
    SectionTitle(if (!canAdd) "Photos and videos" else when (role) { Role.ARTIST -> "Your work"; Role.LABEL -> "Releases and nights"; else -> "Photos and videos" })
    items.forEachIndexed { i, item ->
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            WorkThumb(item, 60.dp)
            OutlinedTextField(item.caption, { t -> onChange(items.toMutableList().also { it[i] = item.copy(caption = t.take(Portfolio.CAPTION_LENGTH)) }) },
                Modifier.weight(1f), placeholder = { Text(if (item.kind == PortfolioItem.Kind.VIDEO) "What's this clip? (optional)" else "Caption (optional)") })
            Column {
                IconButton({ if (i > 0) onChange(items.toMutableList().also { val x = it.removeAt(i); it.add(i - 1, x) }) }, enabled = i > 0) {
                    Icon(Icons.Default.KeyboardArrowUp, "Move up")
                }
                IconButton({ onChange(items.filterIndexed { j, _ -> j != i }) }) { Icon(Icons.Default.Delete, "Remove") }
            }
        }
    }
    if (status != null) {
        Text(status!!, style = MaterialTheme.typography.bodyMedium)
        progress?.let { LinearProgressIndicator({ it }, Modifier.fillMaxWidth()) } ?: LinearProgressIndicator(Modifier.fillMaxWidth())
    } else if (canAdd && room > 0) {
        TextButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }) {
            Icon(Icons.Default.Add, null); Text(if (items.isEmpty()) " Add photos or videos" else " Add more")
        }
    }
    if (!canAdd) Footnote("Photos and videos now go in your posts. Remove these, or keep them here.")
    else Footnote("Up to ${Portfolio.MAX_ITEMS} photos and videos ${when (role) { Role.ARTIST -> "of you performing"; Role.LABEL -> "of releases, artwork, your artists and label nights"; else -> "of the room, stage, sound and a busy night" }}. Videos can be up to ${Portfolio.MAX_VIDEO_SECONDS} seconds and are shrunk to 720p.")
    Notice(error, "Couldn't add everything") { error = null }
}

// MARK: Location

/** The location line under the poster's name. Tapping opens Google Maps. */
@Composable
fun PlaceLine(place: PostPlace, tappable: Boolean = true) {
    val context = LocalContext.current
    Row(Modifier.then(if (tappable) Modifier.clickable { open(context, place.mapsURL) } else Modifier), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Place, null, Modifier.size(14.dp))
        Text(place.label, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** The place on a post's or venue's page: tap for directions in Google Maps. */
@Composable
fun PlaceCard(place: PostPlace) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(PinkSoft).clickable { open(context, place.mapsURL) }.padding(12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Default.Map, null, Modifier.size(32.dp), tint = Pink)
        Column(Modifier.weight(1f)) {
            Text(place.name, fontWeight = FontWeight.Bold)
            if (place.address.isNotEmpty()) Footnote(place.address)
        }
        Text("Open in Maps", color = Pink, style = MaterialTheme.typography.labelMedium)
    }
}

/** A search field with Google Maps suggestions; calls `picked` with the chosen place. */
@Composable
fun PlacePicker(prompt: String, picked: (Place) -> Unit) {
    val nav = LocalNav.current
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf(emptyList<Place>()) }
    var searching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    // Waits until typing pauses, so each search is one request (they cost money past Google's free allowance).
    LaunchedEffect(query) {
        if (query.trim().length < 2) { results = emptyList(); return@LaunchedEffect }
        delay(450)
        searching = true
        try { results = Places.search(query); error = null } catch (e: Exception) { error = e.friendly }
        searching = false
    }
    Screen(prompt, navigation = { TextButton({ nav.pop() }) { Text("Cancel") } }) { pad ->
        Column(Modifier.padding(pad).fillMaxSize()) {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(12.dp), placeholder = { Text("Type a venue name or an address") },
                leadingIcon = { Icon(Icons.Default.Search, null) }, singleLine = true,
                trailingIcon = { if (searching) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) })
            if (error != null) Footnote(error!!, MaterialTheme.colorScheme.error)
            if (query.isEmpty()) Empty("Search Google Maps", Icons.Default.Search, "Type a venue name or an address.")
            LazyColumn {
                items(results) { p ->
                    Column(Modifier.fillMaxWidth().clickable { picked(p); nav.pop() }.padding(horizontal = 16.dp, vertical = 10.dp)) {
                        Text(p.name)
                        if (p.address.isNotEmpty()) Footnote(p.address)
                    }
                }
            }
        }
    }
}

// MARK: Tagged people

/** "With DJ Lo, Flash": each name opens that profile. */
@Composable
fun TagLine(tags: List<PostTag>, linked: Boolean = true) {
    val nav = LocalNav.current
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.AccountBox, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        tags.forEach { t ->
            Row(Modifier.clip(CircleShape).background(MaterialTheme.colorScheme.surfaceVariant)
                .then(if (linked) Modifier.clickable { nav.push { ProfileScreen(t.uid, t.role) } } else Modifier)
                .padding(start = 3.dp, end = 8.dp, top = 3.dp, bottom = 3.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(t.photoURL, t.name, 18.dp)
                Text(" ${t.name}", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, maxLines = 1)
            }
        }
    }
}

/** Search artists, venues and labels and pick who's in the post (up to Post.MAX_TAGS). */
@Composable
fun TagPicker(start: List<PostTag>, onChange: (List<PostTag>) -> Unit, onVenue: (VenueProfile) -> Unit) {
    var tags by remember { mutableStateOf(start) }
    var text by remember { mutableStateOf("") }
    var artists by remember { mutableStateOf(emptyList<ArtistProfile>()) }
    var venues by remember { mutableStateOf(emptyList<VenueProfile>()) }
    var labels by remember { mutableStateOf(emptyList<LabelProfile>()) }
    var loading by remember { mutableStateOf(true) }
    var full by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        runCatching { artists = Market.artists(null); venues = Social.venues() }
        labels = runCatching { Social.labels() }.getOrDefault(emptyList())
        loading = false
    }
    fun toggle(t: PostTag, on: Boolean) {
        val next = Tagging.toggle(t, tags)
        if (next == null) { full = true; return }
        tags = next
        onChange(next)
        if (!on && t.role == Role.VENUE) venues.firstOrNull { it.id == t.uid }?.let(onVenue)
    }
    val found = Tagging.candidates(artists, venues, text, Session.me, Session.blocked, labels = labels).filter { t -> tags.none { it.uid == t.uid } }
    Screen(if (tags.isEmpty()) "Tag people" else "Tagged ${tags.size}") { pad ->
        LazyColumn(Modifier.padding(pad)) {
            item {
                OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().padding(12.dp), placeholder = { Text("Search artists, venues and labels") },
                    leadingIcon = { Icon(Icons.Default.Search, null) }, singleLine = true)
            }
            if (tags.isNotEmpty()) item { SectionTitle("In this post", Modifier.padding(horizontal = 16.dp)) }
            items(tags, key = { "on" + it.uid }) { t ->
                PersonRow(t.photoURL, t.name, t.role.label, { Icon(Icons.Default.CheckCircle, "Tagged", tint = Pink) }) { toggle(t, true) }
            }
            item { SectionTitle(if (text.isEmpty()) "Artists, venues and labels" else "Results", Modifier.padding(horizontal = 16.dp)) }
            if (loading) item { Loading() }
            else if (found.isEmpty() && tags.isEmpty()) item { Empty(if (text.isEmpty()) "Nobody to tag yet" else "No one called \"$text\"", Icons.Outlined.AccountBox, "Only artists, venues and labels on Artist Sphere can be tagged.") }
            items(found, key = { it.uid }) { t ->
                PersonRow(t.photoURL, t.name, t.role.label, { Icon(Icons.Outlined.AddCircleOutline, "Tag") }) { toggle(t, false) }
            }
            item { Box(Modifier.padding(16.dp)) { Footnote("They're told they were tagged, and the post shows on their profile under Tagged. They can remove themselves.") } }
        }
    }
    Notice(if (full) "A post can tag up to ${Post.MAX_TAGS} people." else null, "That's the most") { full = false }
}

// MARK: QR codes

/** A QR code drawn on the phone (no network), crisp at any size. */
@Composable
fun QRCode(text: String, modifier: Modifier = Modifier) {
    val bitmap = remember(text) {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 2))
        val px = IntArray(m.width * m.height) { i -> if (m.get(i % m.width, i / m.width)) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
        android.graphics.Bitmap.createBitmap(px, m.width, m.height, android.graphics.Bitmap.Config.ARGB_8888)
    }
    androidx.compose.foundation.Image(bitmap.asImageBitmap(), "Ticket QR code", modifier, contentScale = ContentScale.Fit,
        filterQuality = androidx.compose.ui.graphics.FilterQuality.None)
}
